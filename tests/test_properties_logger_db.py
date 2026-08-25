"""Property-based tests for logger.py and db.py.

Covers Properties 11-12.

**Validates: Requirements 5.2, 5.6**
"""

from __future__ import annotations

import sys
import types
from datetime import datetime

# ---------------------------------------------------------------------------
# Patch config BEFORE importing any app module so that load_config() does
# not call sys.exit(1) due to a missing .env file in the test environment.
# ---------------------------------------------------------------------------
_fake_config = types.ModuleType("config")
_fake_config.TRANSLATION_API_KEY = "fake_translation_key"
_fake_config.TRANSLATION_API_ENDPOINT = "http://localhost:5000"
_fake_config.LLM_API_KEY = "fake_llm_key"
_fake_config.LLM_API_ENDPOINT = "http://localhost:8000/v1"
_fake_config.LLM_MODEL_NAME = "test-model"
_fake_config.DB_PATH = ":memory:"
sys.modules.setdefault("config", _fake_config)

from hypothesis import assume, given, settings
from hypothesis import strategies as st

from agri_ipm_chatbot.db import DatabaseAccessor
from agri_ipm_chatbot.logger import ConfirmationRecord, build_confirmation_record
from agri_ipm_chatbot.translation import SUPPORTED_LANGUAGE_CODES


# ===========================================================================
# Property 11 — Confirmation deduplication / idempotence (Req 5.6)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 11: Confirmation deduplication / idempotence
@given(
    n=st.integers(min_value=2, max_value=50),
    session_id=st.text(min_size=1, max_size=36),
    remedy=st.text(min_size=1, max_size=100),
)
@settings(max_examples=50)
def test_confirmation_deduplication_idempotence(n, session_id, remedy):
    """Validates: Requirements 5.6

    Inserting the same (session_id, remedy) pair N times must always result
    in exactly one row in the database — INSERT OR IGNORE semantics.
    """
    assume(session_id.strip())
    assume(remedy.strip())

    # Use an in-memory SQLite database to avoid any filesystem side effects.
    accessor = DatabaseAccessor(":memory:")
    accessor.ensure_schema()

    record = ConfirmationRecord(
        timestamp_utc="2025-06-15T10:00:00Z",
        session_id=session_id,
        language_code="en",
        remedy=remedy,
        crop_context=None,
    )

    # Insert N times — all duplicates after the first must be silently ignored.
    for _ in range(n):
        accessor.insert_confirmation(record)

    # Query all rows matching this (session_id, remedy) pair.
    rows = accessor.query_confirmations("2025-06-01", "2025-06-30")
    matching = [
        r for r in rows
        if r["session_id"] == session_id and r["remedy"] == remedy
    ]

    assert len(matching) == 1, (
        f"Expected exactly 1 row for (session_id={session_id!r}, remedy={remedy!r}), "
        f"but found {len(matching)} after {n} insertions."
    )


# ===========================================================================
# Property 12 — Confirmation record structural completeness (Req 5.2)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 12: Confirmation record structural completeness
@given(
    session_id=st.uuids().map(str),
    language_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES)),
    remedy=st.text(min_size=1, max_size=200),
)
@settings(max_examples=50)
def test_confirmation_record_structural_completeness(session_id, language_code, remedy):
    """Validates: Requirements 5.2

    Every ConfirmationRecord built by build_confirmation_record must:
    - Have a non-None, non-empty timestamp_utc in valid ISO-8601 UTC format
    - Have a non-None session_id
    - Have a non-None language_code
    - Have a non-None remedy
    """
    assume(remedy.strip())

    session_state = {
        "session_id": session_id,
        "session_language_code": language_code,
        "last_recommended_remedy": remedy,
        "last_recommended_crop": None,
    }

    record = build_confirmation_record(session_state, "I applied it.")

    # All required fields must be populated.
    assert record.timestamp_utc is not None, "timestamp_utc must not be None"
    assert record.timestamp_utc != "", "timestamp_utc must not be empty"
    assert record.session_id is not None, "session_id must not be None"
    assert record.language_code is not None, "language_code must not be None"
    assert record.remedy is not None, "remedy must not be None"

    # timestamp_utc must be a valid ISO-8601 UTC timestamp.
    try:
        # The format produced by build_confirmation_record is "YYYY-MM-DDTHH:MM:SSZ"
        parsed_ts = datetime.strptime(record.timestamp_utc, "%Y-%m-%dT%H:%M:%SZ")
        assert parsed_ts is not None
    except ValueError as exc:
        raise AssertionError(
            f"timestamp_utc '{record.timestamp_utc}' is not valid ISO-8601 UTC: {exc}"
        ) from exc

    # Verify field values match the input session state.
    assert record.session_id == session_id
    assert record.language_code == language_code
    assert record.remedy == remedy
