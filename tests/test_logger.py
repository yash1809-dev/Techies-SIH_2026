"""Unit tests for logger.py — confirmation detection and logging.

Covers:
  - ConfirmationRecord dataclass
  - APPLICATION_VERBS and REMEDY_PRONOUNS sets
  - is_confirmation(): positive cases, negative cases, None last_recommended_remedy
  - build_confirmation_record(): ISO-8601 timestamp, field population
  - log_confirmation(): successful write, DBWriteError swallowed
"""

from __future__ import annotations

import re
from dataclasses import fields
from datetime import datetime
from unittest.mock import MagicMock, patch

import pytest

# ---------------------------------------------------------------------------
# Import under test.  logger.py has a conditional import for db.DBWriteError
# that works in both package and script context; we use the package path here.
# ---------------------------------------------------------------------------
from agri_ipm_chatbot.logger import (
    APPLICATION_VERBS,
    REMEDY_PRONOUNS,
    ConfirmationRecord,
    build_confirmation_record,
    is_confirmation,
    log_confirmation,
)
from agri_ipm_chatbot.db import DBWriteError


# ===========================================================================
# ConfirmationRecord dataclass
# ===========================================================================


class TestConfirmationRecord:
    def test_has_required_fields(self):
        field_names = {f.name for f in fields(ConfirmationRecord)}
        assert "timestamp_utc" in field_names
        assert "session_id" in field_names
        assert "language_code" in field_names
        assert "remedy" in field_names
        assert "crop_context" in field_names

    def test_can_be_instantiated(self):
        record = ConfirmationRecord(
            timestamp_utc="2025-01-15T10:23:45Z",
            session_id="abc-123",
            language_code="hi",
            remedy="neem oil",
            crop_context="tomato",
        )
        assert record.remedy == "neem oil"
        assert record.crop_context == "tomato"

    def test_crop_context_can_be_none(self):
        record = ConfirmationRecord(
            timestamp_utc="2025-01-15T10:23:45Z",
            session_id="abc-123",
            language_code="en",
            remedy="copper spray",
            crop_context=None,
        )
        assert record.crop_context is None


# ===========================================================================
# Keyword sets
# ===========================================================================


class TestKeywordSets:
    def test_application_verbs_is_frozenset(self):
        assert isinstance(APPLICATION_VERBS, frozenset)

    def test_remedy_pronouns_is_frozenset(self):
        assert isinstance(REMEDY_PRONOUNS, frozenset)

    def test_application_verbs_contains_core_verbs(self):
        for verb in ("applied", "used", "sprayed", "treated"):
            assert verb in APPLICATION_VERBS

    def test_remedy_pronouns_contains_it(self):
        assert "it" in REMEDY_PRONOUNS

    def test_remedy_pronouns_contains_the_treatment(self):
        assert "the treatment" in REMEDY_PRONOUNS


# ===========================================================================
# is_confirmation()
# ===========================================================================


def _state(remedy: str | None = "neem oil spray") -> dict:
    """Return a minimal session_state dict with an optional last_recommended_remedy."""
    return {"last_recommended_remedy": remedy}


class TestIsConfirmation:
    # ------------------------------------------------------------------
    # Positive cases (Req 5.1)
    # ------------------------------------------------------------------

    def test_applied_it(self):
        assert is_confirmation("I applied it yesterday.", _state()) is True

    def test_sprayed_the_treatment(self):
        assert is_confirmation("I sprayed the treatment on all my plants.", _state()) is True

    def test_used_the_remedy(self):
        assert is_confirmation("I used the remedy this morning.", _state()) is True

    def test_treated_with_it(self):
        assert is_confirmation("I treated my crop with it.", _state()) is True

    def test_completed_the_spray(self):
        assert is_confirmation("Completed the spray on field 3.", _state()) is True

    def test_applied_remedy_by_name(self):
        assert is_confirmation("I applied neem oil spray on the leaves.", _state("neem oil spray")) is True

    def test_finished_the_solution(self):
        assert is_confirmation("Finished the solution on all plants.", _state()) is True

    def test_case_insensitive_verb(self):
        assert is_confirmation("APPLIED IT to the field.", _state()) is True

    # ------------------------------------------------------------------
    # Negative cases
    # ------------------------------------------------------------------

    def test_question_about_applying(self):
        """Questions (future/subjunctive mood) should not be classified as confirmations."""
        assert is_confirmation("Should I apply it?", _state()) is False

    def test_future_tense_will_spray(self):
        assert is_confirmation("I will spray the treatment tomorrow.", _state()) is False

    def test_no_verb_match(self):
        """Message with remedy reference but no application verb."""
        assert is_confirmation("The neem oil spray is ready.", _state("neem oil spray")) is False

    def test_no_remedy_reference(self):
        """Message with application verb but no remedy or pronoun reference."""
        assert is_confirmation("I applied some water to the leaves.", _state()) is False

    def test_unrelated_statement(self):
        assert is_confirmation("The weather is nice today.", _state()) is False

    def test_empty_message(self):
        assert is_confirmation("", _state()) is False

    # ------------------------------------------------------------------
    # None last_recommended_remedy always returns False (Req 5.1, design step 4)
    # ------------------------------------------------------------------

    def test_none_remedy_returns_false_with_application_verb(self):
        assert is_confirmation("I applied it.", _state(None)) is False

    def test_none_remedy_returns_false_always(self):
        assert is_confirmation("", _state(None)) is False

    def test_none_remedy_key_missing_returns_false(self):
        """Missing key entirely should behave the same as None."""
        session_state: dict = {}
        assert is_confirmation("I applied it.", session_state) is False


# ===========================================================================
# build_confirmation_record()
# ===========================================================================


class TestBuildConfirmationRecord:
    def _state(self) -> dict:
        return {
            "session_id": "sess-xyz-001",
            "session_language_code": "hi",
            "last_recommended_remedy": "copper fungicide",
            "last_recommended_crop": "wheat",
        }

    def test_returns_confirmation_record_instance(self):
        record = build_confirmation_record(self._state(), "I applied it.")
        assert isinstance(record, ConfirmationRecord)

    def test_session_id_populated(self):
        record = build_confirmation_record(self._state(), "I applied it.")
        assert record.session_id == "sess-xyz-001"

    def test_language_code_populated(self):
        record = build_confirmation_record(self._state(), "I applied it.")
        assert record.language_code == "hi"

    def test_remedy_populated(self):
        record = build_confirmation_record(self._state(), "I applied it.")
        assert record.remedy == "copper fungicide"

    def test_crop_context_populated(self):
        record = build_confirmation_record(self._state(), "I applied it.")
        assert record.crop_context == "wheat"

    def test_crop_context_none_when_absent(self):
        state = {
            "session_id": "sess-001",
            "session_language_code": "en",
            "last_recommended_remedy": "neem oil",
        }
        record = build_confirmation_record(state, "I used it.")
        assert record.crop_context is None

    def test_timestamp_utc_is_non_empty_string(self):
        record = build_confirmation_record(self._state(), "I applied it.")
        assert isinstance(record.timestamp_utc, str)
        assert len(record.timestamp_utc) > 0

    def test_timestamp_utc_is_valid_iso8601(self):
        """timestamp_utc should parse as a valid ISO-8601 UTC timestamp."""
        record = build_confirmation_record(self._state(), "I applied it.")
        # Format: "YYYY-MM-DDTHH:MM:SSZ"
        pattern = r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$"
        assert re.match(pattern, record.timestamp_utc), (
            f"timestamp_utc '{record.timestamp_utc}' does not match ISO-8601 UTC format."
        )

    def test_timestamp_is_recent(self):
        """The generated timestamp should be within a few seconds of now.

        The format is truncated to whole seconds, so we compare at second
        granularity by stripping microseconds from the before/after bounds.
        """
        before = datetime.utcnow().replace(microsecond=0)
        record = build_confirmation_record(self._state(), "I applied it.")
        after = datetime.utcnow().replace(microsecond=0)

        ts = datetime.strptime(record.timestamp_utc, "%Y-%m-%dT%H:%M:%SZ")
        assert before <= ts <= after, (
            f"Timestamp {ts} is not between {before} and {after}."
        )


# ===========================================================================
# log_confirmation()
# ===========================================================================


class TestLogConfirmation:
    def _make_record(self) -> ConfirmationRecord:
        return ConfirmationRecord(
            timestamp_utc="2025-01-15T10:23:45Z",
            session_id="sess-001",
            language_code="en",
            remedy="neem oil",
            crop_context="tomato",
        )

    def test_calls_db_insert_confirmation(self):
        """log_confirmation must call db_accessor.insert_confirmation exactly once."""
        mock_db = MagicMock()
        record = self._make_record()
        log_confirmation(record, mock_db)
        mock_db.insert_confirmation.assert_called_once_with(record, timeout_seconds=2)

    def test_does_not_raise_on_db_write_error(self):
        """DBWriteError must be swallowed so the farmer's session continues."""
        mock_db = MagicMock()
        mock_db.insert_confirmation.side_effect = DBWriteError("disk full")
        record = self._make_record()
        # Must not raise
        log_confirmation(record, mock_db)

    def test_logs_error_on_db_write_error(self):
        """An error log must be emitted on DBWriteError."""
        mock_db = MagicMock()
        mock_db.insert_confirmation.side_effect = DBWriteError("connection lost")
        record = self._make_record()

        with patch("agri_ipm_chatbot.logger._log") as mock_log:
            log_confirmation(record, mock_db)

        mock_log.error.assert_called_once()
        error_call_args = str(mock_log.error.call_args)
        # The error message should contain session_id and remedy (but NOT credentials)
        assert "sess-001" in error_call_args or "session_id" in error_call_args.lower()

    def test_error_log_does_not_contain_credentials(self):
        """The error log message must never include credential values."""
        mock_db = MagicMock()
        mock_db.insert_confirmation.side_effect = DBWriteError("auth error")
        record = self._make_record()

        captured_messages = []
        with patch("agri_ipm_chatbot.logger._log") as mock_log:
            mock_log.error.side_effect = lambda *args, **kwargs: captured_messages.append(args)
            log_confirmation(record, mock_db)

        for msg_parts in captured_messages:
            full_msg = " ".join(str(p) for p in msg_parts)
            # Placeholder credentials from the test .env should not appear
            assert "placeholder-llm-api-key" not in full_msg
            assert "placeholder-translation-api-key" not in full_msg

    def test_returns_none(self):
        """log_confirmation has no return value."""
        mock_db = MagicMock()
        record = self._make_record()
        result = log_confirmation(record, mock_db)
        assert result is None
