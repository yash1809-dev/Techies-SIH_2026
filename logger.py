"""Confirmation detection and logging module for the agri-ipm-chatbot."""
from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import datetime

try:
    from .db import DBWriteError  # package context (tests / installed package)
except ImportError:
    from db import DBWriteError  # script context (streamlit run app.py)

# ---------------------------------------------------------------------------
# Logger
# ---------------------------------------------------------------------------

_log = logging.getLogger("confirmation_logger")

# ---------------------------------------------------------------------------
# ConfirmationRecord dataclass
# ---------------------------------------------------------------------------


@dataclass
class ConfirmationRecord:
    """An in-memory record of a farmer remedy confirmation event."""

    timestamp_utc: str       # ISO-8601 UTC string, e.g. "2025-01-15T10:23:45Z"
    session_id: str          # UUID4 string
    language_code: str       # BCP-47, e.g. "hi", "ta"
    remedy: str              # confirmed remedy name/description
    crop_context: str | None  # nullable crop name/context


# ---------------------------------------------------------------------------
# Keyword sets for confirmation detection heuristic
# ---------------------------------------------------------------------------

APPLICATION_VERBS: frozenset[str] = frozenset({
    "applied",
    "used",
    "sprayed",
    "treated",
    "administered",
    "done",
    "completed",
    "tried",
    "followed",
    "used up",
    "finished",
})

REMEDY_PRONOUNS: frozenset[str] = frozenset({
    "it",
    "the spray",
    "this",
    "that",
    "them",
    "the treatment",
    "the remedy",
    "the solution",
})


# ---------------------------------------------------------------------------
# Public functions
# ---------------------------------------------------------------------------


def is_confirmation(message_english: str, session_state: dict) -> bool:
    """
    Return True if *message_english* appears to confirm that a previously
    recommended remedy has been applied by the farmer.

    Algorithm (5 steps from design.md):
      1. Normalise message to lowercase.
      2. Check if any APPLICATION_VERBS appear in the message.
      3. Check if any REMEDY_REFERENCES appear:
         - The value of session_state["last_recommended_remedy"] (case-insensitive substring)
         - OR any of REMEDY_PRONOUNS appear in the message.
      4. If last_recommended_remedy is None → return False.
      5. Return True iff both conditions (2) and (3) are met.

    Args:
        message_english: The farmer's message translated to English.
        session_state:   Streamlit (or dict-like) session state containing at
                         minimum the key ``"last_recommended_remedy"``.

    Returns:
        True if the message is classified as a Remedy_Confirmation, else False.
    """
    # Step 4 first — no prior remedy means nothing to confirm.
    last_remedy = session_state.get("last_recommended_remedy")
    if last_remedy is None:
        return False

    # Step 1 — normalise to lowercase.
    normalised = message_english.lower()

    # Step 2 — check for any application verb in the message.
    has_application_verb = any(verb in normalised for verb in APPLICATION_VERBS)
    if not has_application_verb:
        return False

    # Step 3 — check for remedy reference: either the remedy name as a
    # substring or any pronoun from REMEDY_PRONOUNS.
    remedy_lower = last_remedy.lower()
    remedy_found = remedy_lower in normalised
    pronoun_found = any(pronoun in normalised for pronoun in REMEDY_PRONOUNS)

    has_remedy_reference = remedy_found or pronoun_found

    # Step 5 — both conditions must be met.
    return has_remedy_reference


def build_confirmation_record(
    session_state: dict,
    message_english: str,  # noqa: ARG001  (reserved for future use / completeness)
) -> ConfirmationRecord:
    """
    Build a :class:`ConfirmationRecord` from the current session state.

    Extracts:
      - ``remedy``        from ``session_state["last_recommended_remedy"]``
      - ``crop_context``  from ``session_state.get("last_recommended_crop")``
      - ``session_id``    from ``session_state["session_id"]``
      - ``language_code`` from ``session_state["session_language_code"]``
      - ``timestamp_utc`` stamped with the current UTC time.

    Args:
        session_state:   Streamlit session state dict.
        message_english: The English-translated farmer message (reserved for
                         potential future enrichment of the record).

    Returns:
        A fully populated :class:`ConfirmationRecord`.
    """
    return ConfirmationRecord(
        timestamp_utc=datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ"),
        session_id=session_state["session_id"],
        language_code=session_state["session_language_code"],
        remedy=session_state["last_recommended_remedy"],
        crop_context=session_state.get("last_recommended_crop"),
    )


def log_confirmation(record: ConfirmationRecord, db_accessor) -> None:
    """
    Persist *record* to the database using *db_accessor*.

    Enforces a 2-second write SLA by passing ``timeout_seconds=2`` to the
    accessor.  On :class:`~db.DBWriteError` the error is logged in a
    structured format and the exception is swallowed so the farmer's session
    continues uninterrupted.  Credentials are never included in the log entry.

    Args:
        record:      The :class:`ConfirmationRecord` to persist.
        db_accessor: A :class:`db.DatabaseAccessor` (or compatible object
                     exposing ``insert_confirmation``).
    """
    try:
        db_accessor.insert_confirmation(record, timeout_seconds=2)
    except DBWriteError as exc:
        _log.error(
            "confirmation_logger: write_failed session_id=%s remedy=%s reason=%s",
            record.session_id,
            record.remedy,
            exc,
        )
        # Exception deliberately swallowed — farmer session must not be interrupted.
