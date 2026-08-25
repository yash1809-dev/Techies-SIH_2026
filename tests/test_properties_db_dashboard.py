"""Property-based tests for db.py analytics queries (dashboard layer).

Covers Properties 13-15.

**Validates: Requirements 6.2, 6.3, 6.5**
"""

from __future__ import annotations

import sys
import types
import uuid
from dataclasses import dataclass
from datetime import date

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
from agri_ipm_chatbot.translation import SUPPORTED_LANGUAGE_CODES

# ---------------------------------------------------------------------------
# Minimal ConfirmationRecord stub (mirrors logger.ConfirmationRecord)
# ---------------------------------------------------------------------------


@dataclass
class _ConfirmationRecord:
    timestamp_utc: str
    session_id: str
    language_code: str
    remedy: str
    crop_context: str | None


# ---------------------------------------------------------------------------
# Shared strategies
# ---------------------------------------------------------------------------

_DATE_STRATEGY = st.dates(
    min_value=date(2020, 1, 1),
    max_value=date(2030, 12, 31),
)

_LANG_STRATEGY = st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES))

_RECORD_STRATEGY = st.fixed_dictionaries({
    "session_id": st.uuids().map(str),
    "language_code": _LANG_STRATEGY,
    "remedy": st.text(min_size=1, max_size=50, alphabet="abcdefghijklmnopqrstuvwxyz "),
    "record_date": _DATE_STRATEGY,
})


def _build_record(d: dict) -> _ConfirmationRecord:
    """Convert a strategy-generated dict to a _ConfirmationRecord."""
    ts = d["record_date"].isoformat() + "T10:00:00Z"
    return _ConfirmationRecord(
        timestamp_utc=ts,
        session_id=str(d["session_id"]),
        language_code=d["language_code"],
        remedy=d["remedy"],
        crop_context=None,
    )


def _setup_db(records: list[dict]) -> DatabaseAccessor:
    """Create an in-memory DB, ensure schema, and insert all records."""
    accessor = DatabaseAccessor(":memory:")
    accessor.ensure_schema()
    for d in records:
        rec = _build_record(d)
        accessor.insert_confirmation(rec)
    return accessor


# ===========================================================================
# Property 13 — Dashboard date range filter correctness (Req 6.2)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 13: Dashboard date range filter correctness
@given(
    records=st.lists(_RECORD_STRATEGY, min_size=0, max_size=20),
    date_range=st.tuples(_DATE_STRATEGY, _DATE_STRATEGY).map(
        lambda t: (min(t), max(t))
    ),
)
@settings(max_examples=50)
def test_date_range_filter_correctness(records, date_range):
    """Validates: Requirements 6.2

    query_confirmations must return only records whose timestamp falls within
    [start_date, end_date] inclusive. No out-of-range records may appear.
    """
    start_date, end_date = date_range
    start_iso = start_date.isoformat()
    end_iso = end_date.isoformat()

    accessor = _setup_db(records)
    results = accessor.query_confirmations(start_iso, end_iso)

    # Bounds used internally by query_confirmations
    lower_bound = start_iso  # "YYYY-MM-DD" — compares lexicographically with timestamps
    upper_bound = end_iso + "T23:59:59Z"

    for row in results:
        ts = row["timestamp_utc"]
        assert ts >= lower_bound, (
            f"Record timestamp {ts!r} is before start_date {start_iso!r}"
        )
        assert ts <= upper_bound, (
            f"Record timestamp {ts!r} is after end bound {upper_bound!r}"
        )

    # No record with a date outside the range should appear.
    for d in records:
        rec_date = d["record_date"].isoformat()
        if rec_date < start_iso or rec_date > end_iso:
            rec_ts = rec_date + "T10:00:00Z"
            matching_in_results = [r for r in results if r["timestamp_utc"] == rec_ts]
            # These may still appear if multiple records share the same timestamp,
            # but records outside the range must NOT appear.
            assert all(
                r["timestamp_utc"] >= lower_bound and r["timestamp_utc"] <= upper_bound
                for r in matching_in_results
            ), (
                f"Record with date {rec_date!r} outside range "
                f"[{start_iso}, {end_iso}] appeared in results."
            )


# ===========================================================================
# Property 14 — Language breakdown percentages consistent (Req 6.3)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 14: Language breakdown percentages consistent
@given(
    records=st.lists(_RECORD_STRATEGY, min_size=1, max_size=50),
)
@settings(max_examples=50)
def test_language_breakdown_percentages_consistent(records):
    """Validates: Requirements 6.3

    The sum of all language breakdown percentages must equal 100.0 ± 0.01.
    Each language's 'count' must equal the number of inserted records with
    that language code (accounting for deduplication via UNIQUE constraint).
    """
    # Use a fixed date range that covers all generated records
    start_iso = "2020-01-01"
    end_iso = "2030-12-31"

    accessor = _setup_db(records)

    # Build the expected counts from the actual inserted rows (after dedup).
    all_rows = accessor.query_confirmations(start_iso, end_iso)
    if not all_rows:
        # All records were deduplicated away — nothing to assert.
        return

    # Count per language in the DB.
    expected_counts: dict[str, int] = {}
    for row in all_rows:
        lang = row["language_code"]
        expected_counts[lang] = expected_counts.get(lang, 0) + 1

    breakdown = accessor.query_language_breakdown(start_iso, end_iso)

    # Sum of percentages must equal 100.0 ± 0.01
    total_pct = sum(item["percentage"] for item in breakdown)
    assert abs(total_pct - 100.0) <= 0.01, (
        f"Percentages sum to {total_pct:.4f}, expected 100.0 ± 0.01"
    )

    # Each language count must match the actual DB count.
    for item in breakdown:
        lang = item["language_code"]
        assert item["count"] == expected_counts.get(lang, 0), (
            f"Language '{lang}' count mismatch: "
            f"breakdown says {item['count']}, "
            f"actual DB count is {expected_counts.get(lang, 0)}"
        )


# ===========================================================================
# Property 15 — Summary statistics consistent (Req 6.5)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 15: Summary statistics consistent
@given(
    records=st.lists(_RECORD_STRATEGY, min_size=0, max_size=30),
)
@settings(max_examples=50)
def test_summary_statistics_consistent(records):
    """Validates: Requirements 6.5

    query_summary_stats must return:
    - unique_sessions == number of distinct session_ids in the date range
    - total_confirmations == number of rows in the date range (after dedup)
    """
    start_iso = "2020-01-01"
    end_iso = "2030-12-31"

    accessor = _setup_db(records)

    # Ground truth from the actual inserted rows.
    all_rows = accessor.query_confirmations(start_iso, end_iso)
    expected_unique_sessions = len({r["session_id"] for r in all_rows})
    expected_total = len(all_rows)

    stats = accessor.query_summary_stats(start_iso, end_iso)

    assert stats["unique_sessions"] == expected_unique_sessions, (
        f"unique_sessions mismatch: got {stats['unique_sessions']}, "
        f"expected {expected_unique_sessions}"
    )
    assert stats["total_confirmations"] == expected_total, (
        f"total_confirmations mismatch: got {stats['total_confirmations']}, "
        f"expected {expected_total}"
    )
