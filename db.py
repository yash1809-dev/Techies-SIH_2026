"""SQLite accessor — schema creation and queries for the agri-ipm-chatbot."""

from __future__ import annotations

import sqlite3
from typing import Any


# ---------------------------------------------------------------------------
# Custom exceptions
# ---------------------------------------------------------------------------

class DBWriteError(Exception):
    """Raised when an INSERT operation fails due to a sqlite3.Error."""


class DBTimeoutError(Exception):
    """Raised when a DB operation exceeds the requested timeout."""


# ---------------------------------------------------------------------------
# Schema DDL (must match design.md exactly)
# ---------------------------------------------------------------------------

_CREATE_TABLE_SQL = """
CREATE TABLE IF NOT EXISTS confirmations (
    id                INTEGER  PRIMARY KEY AUTOINCREMENT,
    timestamp_utc     TEXT     NOT NULL,
    session_id        TEXT     NOT NULL,
    language_code     TEXT     NOT NULL,
    remedy            TEXT     NOT NULL,
    crop_context      TEXT,
    UNIQUE (session_id, remedy)
);
"""

_CREATE_INDEX_TIMESTAMP_SQL = """
CREATE INDEX IF NOT EXISTS idx_confirmations_timestamp
    ON confirmations (timestamp_utc);
"""

_CREATE_INDEX_LANGUAGE_SQL = """
CREATE INDEX IF NOT EXISTS idx_confirmations_language
    ON confirmations (language_code);
"""


# ---------------------------------------------------------------------------
# DatabaseAccessor
# ---------------------------------------------------------------------------

class DatabaseAccessor:
    """
    Thin SQLite wrapper.  Manages a single connection for MVP; handles schema
    creation, inserts, and the three analytics queries used by dashboard.py.

    All SQL is encapsulated here — no other module writes raw SQL.
    """

    def __init__(self, db_path: str) -> None:
        """
        Store the database path and open a single SQLite connection.

        Args:
            db_path: Filesystem path to the SQLite file.  Will be created if
                     it does not exist (SQLite behaviour).
        """
        self._db_path = db_path
        self._conn = sqlite3.connect(db_path, check_same_thread=False)
        # Return rows as dict-like objects via sqlite3.Row factory so that
        # callers receive proper dict instances after dict() conversion.
        self._conn.row_factory = sqlite3.Row

    # ------------------------------------------------------------------
    # Schema management
    # ------------------------------------------------------------------

    def ensure_schema(self) -> None:
        """
        Create the confirmations table and its indexes if they do not already
        exist.  Safe to call multiple times — all statements use IF NOT EXISTS.
        """
        cursor = self._conn.cursor()
        cursor.executescript(
            _CREATE_TABLE_SQL
            + _CREATE_INDEX_TIMESTAMP_SQL
            + _CREATE_INDEX_LANGUAGE_SQL
        )
        self._conn.commit()

    # ------------------------------------------------------------------
    # Write operations
    # ------------------------------------------------------------------

    def insert_confirmation(
        self,
        record: Any,
        timeout_seconds: int = 2,
    ) -> None:
        """
        Insert a ConfirmationRecord into the database.

        Uses INSERT OR IGNORE so that duplicate (session_id, remedy) pairs are
        silently skipped, satisfying the deduplication requirement (Req 5.6).

        Args:
            record: A ConfirmationRecord dataclass instance (or any object with
                    the matching attributes: timestamp_utc, session_id,
                    language_code, remedy, crop_context).
            timeout_seconds: Accepted for interface compatibility; SQLite does
                             not support async timeouts natively for single-
                             threaded connections, so this parameter is stored
                             but not enforced in the MVP implementation.

        Raises:
            DBWriteError: On any sqlite3.Error during the INSERT.
        """
        # Store timeout for potential future enforcement / logging.
        _timeout = timeout_seconds  # noqa: F841  (kept for interface compat.)

        sql = """
        INSERT OR IGNORE INTO confirmations
            (timestamp_utc, session_id, language_code, remedy, crop_context)
        VALUES
            (?, ?, ?, ?, ?)
        """
        try:
            self._conn.execute(
                sql,
                (
                    record.timestamp_utc,
                    record.session_id,
                    record.language_code,
                    record.remedy,
                    record.crop_context,
                ),
            )
            self._conn.commit()
        except sqlite3.Error as exc:
            raise DBWriteError(
                f"Failed to insert confirmation for session={record.session_id} "
                f"remedy={record.remedy!r}: {exc}"
            ) from exc

    # ------------------------------------------------------------------
    # Read operations (used by dashboard.py)
    # ------------------------------------------------------------------

    def query_confirmations(
        self,
        start_date: str,
        end_date: str,
        timeout_seconds: int = 3,
    ) -> list[dict]:
        """
        Return all confirmation records whose timestamp_utc falls within the
        inclusive date range [start_date, end_date].

        Args:
            start_date: ISO date string "YYYY-MM-DD" (inclusive lower bound).
            end_date:   ISO date string "YYYY-MM-DD" (inclusive upper bound).
                        The full day is included by comparing against
                        end_date + "T23:59:59Z".
            timeout_seconds: Accepted for interface compatibility.

        Returns:
            A list of dicts with keys matching the confirmations table columns.
        """
        _timeout = timeout_seconds  # noqa: F841

        sql = """
        SELECT id, timestamp_utc, session_id, language_code, remedy, crop_context
        FROM   confirmations
        WHERE  timestamp_utc >= ?
          AND  timestamp_utc <= ?
        ORDER BY timestamp_utc ASC
        """
        end_bound = end_date + "T23:59:59Z"
        cursor = self._conn.execute(sql, (start_date, end_bound))
        return [dict(row) for row in cursor.fetchall()]

    def query_language_breakdown(
        self,
        start_date: str,
        end_date: str,
        timeout_seconds: int = 3,
    ) -> list[dict]:
        """
        Return a breakdown of confirmation records by language code, including
        the absolute count and the percentage share of the total, for the
        given date range.

        Args:
            start_date: ISO date string "YYYY-MM-DD" (inclusive lower bound).
            end_date:   ISO date string "YYYY-MM-DD" (inclusive upper bound).
            timeout_seconds: Accepted for interface compatibility.

        Returns:
            A list of dicts, each with keys:
              - ``language_code``: BCP-47 language code (str)
              - ``count``: number of records for this language (int)
              - ``percentage``: share of total records (float, 0–100)
        """
        _timeout = timeout_seconds  # noqa: F841

        end_bound = end_date + "T23:59:59Z"

        # Total rows in range — used to compute percentages.
        total_sql = """
        SELECT COUNT(*) AS total
        FROM   confirmations
        WHERE  timestamp_utc >= ?
          AND  timestamp_utc <= ?
        """
        total_row = self._conn.execute(total_sql, (start_date, end_bound)).fetchone()
        total: int = total_row["total"] if total_row else 0

        if total == 0:
            return []

        breakdown_sql = """
        SELECT language_code,
               COUNT(*) AS count
        FROM   confirmations
        WHERE  timestamp_utc >= ?
          AND  timestamp_utc <= ?
        GROUP BY language_code
        ORDER BY count DESC
        """
        cursor = self._conn.execute(breakdown_sql, (start_date, end_bound))
        rows = cursor.fetchall()

        return [
            {
                "language_code": row["language_code"],
                "count": row["count"],
                "percentage": row["count"] / total * 100,
            }
            for row in rows
        ]

    def query_summary_stats(
        self,
        start_date: str,
        end_date: str,
        timeout_seconds: int = 3,
    ) -> dict:
        """
        Return aggregate statistics for the given date range.

        Args:
            start_date: ISO date string "YYYY-MM-DD" (inclusive lower bound).
            end_date:   ISO date string "YYYY-MM-DD" (inclusive upper bound).
            timeout_seconds: Accepted for interface compatibility.

        Returns:
            A dict with keys:
              - ``unique_sessions``: number of distinct session_id values (int)
              - ``total_confirmations``: total number of rows (int)
        """
        _timeout = timeout_seconds  # noqa: F841

        sql = """
        SELECT COUNT(DISTINCT session_id) AS unique_sessions,
               COUNT(*)                  AS total_confirmations
        FROM   confirmations
        WHERE  timestamp_utc >= ?
          AND  timestamp_utc <= ?
        """
        end_bound = end_date + "T23:59:59Z"
        row = self._conn.execute(sql, (start_date, end_bound)).fetchone()

        if row is None:
            return {"unique_sessions": 0, "total_confirmations": 0}

        return {
            "unique_sessions": row["unique_sessions"],
            "total_confirmations": row["total_confirmations"],
        }
