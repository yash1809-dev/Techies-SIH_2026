"""Unit tests for config.py — credential and configuration loader.

Covers optional translation variable handling and required LLM variable enforcement.

Requirements: 5.1, 5.2, 5.3, 5.4
"""

from __future__ import annotations

import logging
import sys
import types
from unittest.mock import patch

import pytest

# ---------------------------------------------------------------------------
# Provide a stub config in sys.modules so that importing agri_ipm_chatbot.config
# for the first time does not trigger load_config() -> sys.exit(1) when the
# real .env is absent.  Each test reloads config behaviour via patching.
# ---------------------------------------------------------------------------
_fake_config = types.ModuleType("config")
_fake_config.TRANSLATION_API_KEY = ""
_fake_config.TRANSLATION_API_ENDPOINT = ""
_fake_config.LLM_API_KEY = "fake_llm_key"
_fake_config.LLM_API_ENDPOINT = "http://localhost:8000/v1"
_fake_config.LLM_MODEL_NAME = "test-model"
_fake_config.DB_PATH = ":memory:"
sys.modules.setdefault("config", _fake_config)

import agri_ipm_chatbot.config as config_mod  # noqa: E402  (import after sys.modules patch)


# ---------------------------------------------------------------------------
# Helper — base env with only the three required LLM vars present.
# ---------------------------------------------------------------------------
_LLM_ONLY_ENV = {
    "LLM_API_KEY": "fake_llm_key",
    "LLM_API_ENDPOINT": "http://localhost:8000/v1",
    "LLM_MODEL_NAME": "test-model",
}


class _CapturingHandler(logging.Handler):
    """Accumulates log records emitted during a test."""

    def __init__(self) -> None:
        super().__init__()
        self.records: list[logging.LogRecord] = []

    def emit(self, record: logging.LogRecord) -> None:
        self.records.append(record)


# ===========================================================================
# Test 1 — Translation vars are optional (Requirements 5.1, 5.3)
# ===========================================================================

def test_translation_vars_are_optional():
    """load_config() must not call sys.exit when translation vars are absent.

    Only LLM_API_KEY, LLM_API_ENDPOINT, and LLM_MODEL_NAME are present in the
    environment; TRANSLATION_API_KEY and TRANSLATION_API_ENDPOINT are absent.
    sys.exit must never be called.
    """
    env = dict(_LLM_ONLY_ENV)  # no translation vars

    with patch("sys.exit") as mock_exit:
        with patch.dict("os.environ", env, clear=True):
            with patch.object(config_mod, "load_dotenv", return_value=True):
                config_mod.load_config()

    mock_exit.assert_not_called()


# ===========================================================================
# Test 2 — INFO log emitted when translation vars are absent (Requirements 5.2, 5.4)
# ===========================================================================

def test_info_log_emitted_when_translation_vars_absent():
    """Exactly one INFO record must be emitted naming the missing translation vars.

    The log message must mention the variable names (TRANSLATION_API_KEY and/or
    TRANSLATION_API_ENDPOINT) but must not contain any credential values.
    """
    env = dict(_LLM_ONLY_ENV)  # no translation vars

    handler = _CapturingHandler()
    handler.setLevel(logging.DEBUG)
    # Attach to the config module's logger specifically
    config_logger = logging.getLogger("agri_ipm_chatbot.config")
    config_logger.addHandler(handler)
    config_logger.setLevel(logging.DEBUG)

    try:
        with patch("sys.exit"):
            with patch.dict("os.environ", env, clear=True):
                with patch.object(config_mod, "load_dotenv", return_value=True):
                    config_mod.load_config()
    finally:
        config_logger.removeHandler(handler)

    info_records = [r for r in handler.records if r.levelno == logging.INFO]
    assert len(info_records) == 1, (
        f"Expected exactly 1 INFO record, got {len(info_records)}: "
        + str([r.getMessage() for r in info_records])
    )

    msg = info_records[0].getMessage()

    # Variable names must appear in the message
    assert "TRANSLATION_API_KEY" in msg or "TRANSLATION_API_ENDPOINT" in msg, (
        f"Expected variable names in log message, got: {msg!r}"
    )

    # Credential values must NOT appear — env has no translation creds so there's
    # nothing to leak; verify the LLM key is also absent as a sanity check.
    assert env["LLM_API_KEY"] not in msg, (
        f"LLM credential value leaked into log message: {msg!r}"
    )


# ===========================================================================
# Test 3 — LLM vars remain required (Requirements 5.1, 5.3)
# ===========================================================================

def test_llm_vars_still_required():
    """load_config() must call sys.exit(1) when LLM_API_KEY is absent.

    Translation vars being optional must not relax the requirement that LLM
    credentials are still fatal when missing.
    """
    # Env without LLM_API_KEY
    env = {
        "LLM_API_ENDPOINT": "http://localhost:8000/v1",
        "LLM_MODEL_NAME": "test-model",
        # intentionally no LLM_API_KEY
    }

    with patch("sys.exit") as mock_exit:
        with patch.dict("os.environ", env, clear=True):
            with patch.object(config_mod, "load_dotenv", return_value=True):
                config_mod.load_config()

    mock_exit.assert_called_once_with(1)
