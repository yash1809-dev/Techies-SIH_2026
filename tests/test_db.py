"""Unit tests for db.py — SQLite database accessor."""

from __future__ import annotations

import sqlite3
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone

import pytest

from agri_ipm_chatbot.db import DBWriteError, DatabaseAccessor


# ---------------------------------------------------------------------------
# Minimal ConfirmationRecord stub (mirrors logger.ConfirmationRecord)
# ---------------------------------------------------------------------------

@dataclass
class ConfirmationRecord:
    timestamp_utc: str
    session_id: str
    language_code: str
    remedy: str
    crop_context: str | None


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _utc_iso(dt: datetime) -> str:
    """Format a datetime as the ISO-8601 UTC string used in the DB."""
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def _make_record(
    session_id: str = "sess-001",
    remedy: str = "neem oil spray",
    language_code: str = "en",
    crop_context: str | None = "tomato",
    timestamp_utc: str | None = None,
) -> ConfirmationRecord:
    if timestamp_utc is None:
        timestamp_utc = _utc_iso(datetime(2025, 6, 15, 10, 0, 0, tzinfo=timezone.utc))
    return ConfirmationRecord(
        timestamp_utc=timestamp_utc,
        session_id=session_id,
        language_code=language_code,
        remedy=remedy,
        crop_context=crop_context,
    )


@pytest.fixture
def db(tmp_path) -> DatabaseAccessor:
    """Return a fresh in-memory-like DatabaseAccessor with schema already created."""
    accessor = DatabaseAccessor(str(tmp_path / "test.db"))
    accessor.ensure_schema()
    return accessor


# ---------------------------------------------------------------------------
# Schema
# ---------------------------------------------------------------------------

class TestEnsureSchema:
    def test_creates_table(self, db: DatabaseAccessor) -> None:
        """ensure_schema should create the confirmations table."""
        cursor = db._conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='confirmations'"
        )
        assert cursor.fetchone() is not None

    def test_creates_timestamp_index(self, db: DatabaseAccessor) -> None:
        cursor = db._conn.execute(
            "SELECT name FROM sqlite_master WHERE type='index' "
            "AND name='idx_confirmations_timestamp'"
        )
        assert cursor.fetchone() is not None

    def test_creates_language_index(self, db: DatabaseAccessor) -> None:
        cursor = db._conn.execute(
            "SELECT name FROM sqlite_master WHERE type='index' "
            "AND name='idx_confirmations_language'"
        )
        assert cursor.fetchone() is not None

    def test_idempotent(self, db: DatabaseAccessor) -> None:
        """Calling ensure_schema a second time must not raise."""
        db.ensure_schema()  # first call is in the fixture; this is the second


# ---------------------------------------------------------------------------
# insert_confirmation
# ---------------------------------------------------------------------------

class TestInsertConfirmation:
    def test_insert_and_retrieve(self, db: DatabaseAccessor) -> None:
        """Inserted record should be retrievable via a direct SQL query."""
        record = _make_record()
        db.insert_confirmation(record)

        cursor = db._conn.execute("SELECT * FROM confirmations")
        rows = cursor.fetchall()
        assert len(rows) == 1
        assert rows[0]["session_id"] == record.session_id
        assert rows[0]["remedy"] == record.remedy
        assert rows[0]["language_code"] == record.language_code
        assert rows[0]["timestamp_utc"] == record.timestamp_utc
        assert rows[0]["crop_context"] == record.crop_context

    def test_insert_with_null_crop_context(self, db: DatabaseAccessor) -> None:
        """crop_context is nullable; NULL inserts must succeed."""
        record = _make_record(crop_context=None)
        db.insert_confirmation(record)

        cursor = db._conn.execute("SELECT crop_context FROM confirmations")
        assert cursor.fetchone()["crop_context"] is None

    def test_deduplication_same_session_and_remedy(self, db: DatabaseAccessor) -> None:
        """
        Inserting the same (session_id, remedy) twice must not raise and must
        result in exactly one row (INSERT OR IGNORE deduplication).
        """
        record = _make_record()
        db.insert_confirmation(record)
        db.insert_confirmation(record)  # duplicate — must be silently ignored

        cursor = db._conn.execute("SELECT COUNT(*) AS n FROM confirmations")
        assert cursor.fetchone()["n"] == 1

    def test_different_remedy_same_session_creates_two_rows(
        self, db: DatabaseAccessor
    ) -> None:
        """Different remedies in the same session are distinct records."""
        db.insert_confirmation(_make_record(remedy="neem oil"))
        db.insert_confirmation(_make_record(remedy="copper fungicide"))

        cursor = db._conn.execute("SELECT COUNT(*) AS n FROM confirmations")
        assert cursor.fetchone()["n"] == 2

    def test_raises_db_write_error_on_sqlite_error(
        self, tmp_path
    ) -> None:
        """
        DBWriteError must be raised when the connection is closed and an
        INSERT is attempted, triggering a sqlite3.Error.
        """
        accessor = DatabaseAccessor(str(tmp_path / "closed.db"))
        accessor.ensure_schema()
        # Force an error by closing the connection before inserting.
        accessor._conn.close()

        with pytest.raises(DBWriteError):
            accessor.insert_confirmation(_make_record())


# ---------------------------------------------------------------------------
# query_confirmations
# ---------------------------------------------------------------------------

class TestQueryConfirmations:
    def _populate(self, db: DatabaseAccessor) -> None:
        """Insert three records spanning different dates."""
        db.insert_confirmation(_make_record(
            session_id="s1", remedy="remedy-a",
            timestamp_utc="2025-06-10T08:00:00Z",
        ))
        db.insert_confirmation(_make_record(
            session_id="s2", remedy="remedy-b",
            timestamp_utc="2025-06-15T12:00:00Z",
        ))
        db.insert_confirmation(_make_record(
            session_id="s3", remedy="remedy-c",
            timestamp_utc="2025-06-20T20:00:00Z",
        ))

    def test_returns_records_in_range(self, db: DatabaseAccessor) -> None:
        self._populate(db)
        results = db.query_confirmations("2025-06-10", "2025-06-15")
        assert len(results) == 2
        remedies = {r["remedy"] for r in results}
        assert remedies == {"remedy-a", "remedy-b"}

    def test_inclusive_bounds(self, db: DatabaseAccessor) -> None:
        """Records on the start date and end date must be included."""
        self._populate(db)
        results = db.query_confirmations("2025-06-10", "2025-06-20")
        assert len(results) == 3

    def test_empty_range_returns_empty_list(self, db: DatabaseAccessor) -> None:
        self._populate(db)
        results = db.query_confirmations("2025-01-01", "2025-01-31")
        assert results == []

    def test_returns_list_of_dicts(self, db: DatabaseAccessor) -> None:
        self._populate(db)
        results = db.query_confirmations("2025-06-01", "2025-06-30")
        assert isinstance(results, list)
        for item in results:
            assert isinstance(item, dict)

    def test_no_records_in_db_returns_empty_list(self, db: DatabaseAccessor) -> None:
        results = db.query_confirmations("2025-06-01", "2025-06-30")
        assert results == []

    def test_excludes_records_outside_range(self, db: DatabaseAccessor) -> None:
        self._populate(db)
        results = db.query_confirmations("2025-06-15", "2025-06-19")
        remedies = {r["remedy"] for r in results}
        assert "remedy-a" not in remedies
        assert "remedy-c" not in remedies


# ---------------------------------------------------------------------------
# query_language_breakdown
# ---------------------------------------------------------------------------

class TestQueryLanguageBreakdown:
    def _populate(self, db: DatabaseAccessor) -> None:
        rows = [
            ("s1", "r1", "hi"),
            ("s2", "r2", "hi"),
            ("s3", "r3", "en"),
        ]
        for session_id, remedy, lang in rows:
            db.insert_confirmation(_make_record(
                session_id=session_id,
                remedy=remedy,
                language_code=lang,
                timestamp_utc="2025-06-15T10:00:00Z",
            ))

    def test_counts_per_language(self, db: DatabaseAccessor) -> None:
        self._populate(db)
        result = db.query_language_breakdown("2025-06-01", "2025-06-30")
        counts = {r["language_code"]: r["count"] for r in result}
        assert counts["hi"] == 2
        assert counts["en"] == 1

    def test_percentages_sum_to_100(self, db: DatabaseAccessor) -> None:
        self._populate(db)
        result = db.query_language_breakdown("2025-06-01", "2025-06-30")
        total_pct = sum(r["percentage"] for r in result)
        assert abs(total_pct - 100.0) < 0.01

    def test_empty_range_returns_empty_list(self, db: DatabaseAccessor) -> None:
        self._populate(db)
        result = db.query_language_breakdown("2025-01-01", "2025-01-31")
        assert result == []

    def test_returns_list_of_dicts_with_required_keys(
        self, db: DatabaseAccessor
    ) -> None:
        self._populate(db)
        result = db.query_language_breakdown("2025-06-01", "2025-06-30")
        for item in result:
            assert "language_code" in item
            assert "count" in item
            assert "percentage" in item


# ---------------------------------------------------------------------------
# query_summary_stats
# ---------------------------------------------------------------------------

class TestQuerySummaryStats:
    def _populate(self, db: DatabaseAccessor) -> None:
        rows = [
            ("sess-A", "remedy-1"),
            ("sess-A", "remedy-2"),  # same session, different remedy
            ("sess-B", "remedy-1"),
        ]
        for session_id, remedy in rows:
            db.insert_confirmation(_make_record(
                session_id=session_id,
                remedy=remedy,
                timestamp_utc="2025-06-15T10:00:00Z",
            ))

    def test_unique_sessions_and_total_confirmations(
        self, db: DatabaseAccessor
    ) -> None:
        self._populate(db)
        stats = db.query_summary_stats("2025-06-01", "2025-06-30")
        assert stats["unique_sessions"] == 2
        assert stats["total_confirmations"] == 3

    def test_empty_range_returns_zeros(self, db: DatabaseAccessor) -> None:
        self._populate(db)
        stats = db.query_summary_stats("2025-01-01", "2025-01-31")
        assert stats["unique_sessions"] == 0
        assert stats["total_confirmations"] == 0

    def test_returns_dict_with_required_keys(self, db: DatabaseAccessor) -> None:
        stats = db.query_summary_stats("2025-06-01", "2025-06-30")
        assert "unique_sessions" in stats
        assert "total_confirmations" in stats

    def test_empty_db_returns_zeros(self, db: DatabaseAccessor) -> None:
        stats = db.query_summary_stats("2025-06-01", "2025-06-30")
        assert stats == {"unique_sessions": 0, "total_confirmations": 0}
