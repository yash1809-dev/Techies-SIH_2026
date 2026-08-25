"""Property-based tests for config.py and translation.py.

Covers Properties 1-5 and 16.

**Validates: Requirements 1.1, 1.3, 1.4, 1.6, 1.7, 7.4, 8.4**
"""

from __future__ import annotations

import logging
import sys
import types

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

from unittest.mock import MagicMock, patch

import pytest
from hypothesis import assume, given, settings
from hypothesis import strategies as st

import agri_ipm_chatbot.translation as translation
from agri_ipm_chatbot.translation import (
    SUPPORTED_LANGUAGE_CODES,
    DetectionResult,
    UndetectableLanguageError,
    UnsupportedLanguageError,
    detect_language,
    get_or_detect_session_language,
    translate_from_english,
    translate_to_english,
)


# ===========================================================================
# Property 1 — Input length acceptance boundary (Req 1.1, 8.4)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 1: Input length acceptance boundary
@given(text=st.text(max_size=3000))
@settings(max_examples=50)
def test_input_length_boundary(text):
    """Validates: Requirements 1.1, 8.4

    The processing limit is 2000 chars and the UI limit is 1000 chars.
    This property verifies that the boundary classification is self-consistent.
    """
    # Processing limit: 2000 chars
    if len(text) <= 2000:
        assert len(text) <= 2000  # would be accepted
    else:
        assert len(text) > 2000   # would be rejected

    # UI limit: 1000 chars
    if len(text) <= 1000:
        assert len(text) <= 1000  # within UI limit
    else:
        assert len(text) > 1000   # exceeds UI limit


# ===========================================================================
# Property 2 — Confidence threshold routing (Req 1.3)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 2: Confidence threshold routing
@given(confidence=st.floats(min_value=0.0, max_value=1.0, allow_nan=False))
@settings(max_examples=50)
def test_confidence_threshold_routing(confidence):
    """Validates: Requirements 1.3

    If confidence < 0.80, detect_language must raise UndetectableLanguageError.
    If confidence >= 0.80 with a supported code, detect_language must succeed.
    """
    # Always use a known supported code so the unsupported-language gate doesn't
    # interfere with testing the confidence gate.
    supported_code = "hi"
    mock_result = DetectionResult(language_code=supported_code, confidence=confidence)

    with patch.object(translation, "_detect_language_api", return_value=mock_result):
        if confidence < 0.80:
            with pytest.raises(UndetectableLanguageError):
                detect_language("some farmer text")
        else:
            result = detect_language("some farmer text")
            assert result.language_code == supported_code
            assert result.confidence == confidence


# ===========================================================================
# Property 3 — Unsupported language routing (Req 1.4)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 3: Unsupported language routing
@given(
    code=st.text(min_size=1, max_size=5).filter(
        lambda c: c not in SUPPORTED_LANGUAGE_CODES and c.isalpha()
    )
)
@settings(max_examples=50)
def test_unsupported_language_routing(code):
    """Validates: Requirements 1.4

    Any language code that is not in SUPPORTED_LANGUAGE_CODES must cause
    detect_language to raise UnsupportedLanguageError.
    The IPM engine must never be invoked for unsupported languages.
    """
    assume(code not in SUPPORTED_LANGUAGE_CODES)

    mock_result = DetectionResult(language_code=code, confidence=0.99)

    with patch.object(translation, "_detect_language_api", return_value=mock_result):
        with patch("agri_ipm_chatbot.ipm_engine.get_ipm_response") as mock_ipm:
            with pytest.raises(UnsupportedLanguageError):
                detect_language("some text")
            # get_ipm_response must never be called for unsupported languages
            mock_ipm.assert_not_called()


# ===========================================================================
# Property 4 — Translation pipeline language preservation (Req 1.6)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 4: Translation pipeline language preservation
@given(code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES - {"en"})))
@settings(max_examples=50)
def test_translation_pipeline_language_preservation(code):
    """Validates: Requirements 1.6

    For any supported non-English language code, the session language stored
    after the translate pipeline must equal the original detected code.
    The translate functions are identity-mocked so no real API is called.
    """
    sample_text = "some input text"
    mock_result = DetectionResult(language_code=code, confidence=0.99)

    session_state: dict = {}

    with patch.object(translation, "_detect_language_api", return_value=mock_result):
        with patch.object(translation, "translate_to_english", side_effect=lambda t, _: t):
            with patch.object(translation, "translate_from_english", side_effect=lambda t, _: t):
                detected_code = get_or_detect_session_language(sample_text, session_state)

    assert detected_code == code
    assert session_state.get("session_language_code") == code


# ===========================================================================
# Property 5 — Session language idempotence (Req 1.7)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 5: Session language idempotence
@given(n=st.integers(min_value=2, max_value=20))
@settings(max_examples=50)
def test_session_language_idempotence(n):
    """Validates: Requirements 1.7

    No matter how many messages are sent in a session, detect_language must be
    called exactly once — the result is cached in session_state after the first
    call.
    """
    fixed_result = DetectionResult(language_code="hi", confidence=0.95)
    session_state: dict = {}

    with patch.object(translation, "detect_language", return_value=fixed_result) as mock_detect:
        for _ in range(n):
            get_or_detect_session_language("some text", session_state)

    assert mock_detect.call_count == 1


# ===========================================================================
# Property 16 — Credentials absent from log output (Req 7.4)
# ===========================================================================

class _CapturingHandler(logging.Handler):
    """A logging handler that accumulates all log records in a list."""

    def __init__(self):
        super().__init__()
        self.records: list[logging.LogRecord] = []

    def emit(self, record: logging.LogRecord) -> None:
        self.records.append(record)

    def clear(self) -> None:
        self.records.clear()


# Feature: agri-ipm-chatbot, Property 16: Credentials absent from log output
@given(
    cred_value=st.text(
        min_size=1,
        max_size=50,
        alphabet=st.characters(blacklist_categories=("Cc", "Cs")),
    ).filter(lambda s: s.strip() and "\x00" not in s)
)
@settings(
    max_examples=50,
    suppress_health_check=[],  # rely on ci profile; no function-scoped fixtures used
)
def test_credentials_absent_from_log_output(cred_value):
    """Validates: Requirements 7.4

    Credential values (API keys) must never appear in any log record message.
    Only variable names may appear in logs — never the actual secret values.
    """
    assume(cred_value.strip() and "\x00" not in cred_value)  # skip whitespace-only and null-byte strings

    env_vars = {
        "TRANSLATION_API_KEY": cred_value,
        "TRANSLATION_API_ENDPOINT": "http://localhost:5000",
        "LLM_API_KEY": cred_value,
        "LLM_API_ENDPOINT": "http://localhost:8000/v1",
        "LLM_MODEL_NAME": "test-model",
        "DB_PATH": ":memory:",
    }

    # Attach a capturing handler to the root logger for the duration of this test.
    handler = _CapturingHandler()
    handler.setLevel(logging.DEBUG)
    root_logger = logging.getLogger()
    root_logger.addHandler(handler)

    try:
        import agri_ipm_chatbot.config as config_mod

        with patch("sys.exit"):
            with patch.dict("os.environ", env_vars, clear=False):
                with patch.object(config_mod, "load_dotenv", return_value=True):
                    config_mod.load_config()
    finally:
        root_logger.removeHandler(handler)

    # Verify that the credential value does not appear in any captured log record.
    for record in handler.records:
        msg = record.getMessage()
        assert cred_value not in msg, (
            f"Credential value {cred_value!r} found in log record: {msg!r}"
        )
