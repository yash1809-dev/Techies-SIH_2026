"""Property-based tests for localized-system-prompts feature.

Covers Properties 1-10 as defined in the localized-system-prompts spec.

**Validates: Requirements 1.1, 1.2, 1.7, 2.2, 2.3, 2.4, 2.6, 3.3, 3.5,
             4.1, 4.3, 4.4, 4.5, 6.5, 6.6, 7.2, 8.1**
"""

from __future__ import annotations

import logging
import sys
import types
from unittest.mock import MagicMock, patch

# ---------------------------------------------------------------------------
# Patch config BEFORE importing any app module so that load_config() does
# not call sys.exit(1) due to a missing .env file in the test environment.
# The fake key must be non-empty so TRANSLATION_API_AVAILABLE evaluates True.
# ---------------------------------------------------------------------------
_fake_config = types.ModuleType("config")
_fake_config.TRANSLATION_API_KEY = "fake_translation_key"
_fake_config.TRANSLATION_API_ENDPOINT = "http://localhost:5000"
_fake_config.LLM_API_KEY = "fake_llm_key"
_fake_config.LLM_API_ENDPOINT = "http://localhost:8000/v1"
_fake_config.LLM_MODEL_NAME = "test-model"
_fake_config.DB_PATH = ":memory:"
sys.modules.setdefault("config", _fake_config)

from hypothesis import given, settings
from hypothesis import strategies as st

import agri_ipm_chatbot.ipm_engine as _ipm_engine_module
from agri_ipm_chatbot.ipm_engine import (
    SYSTEM_PROMPTS,
    get_ipm_response,
    get_system_prompt,
)
from agri_ipm_chatbot.translation import (
    SUPPORTED_LANGUAGE_CODES,
    get_session_language,
)

# ---------------------------------------------------------------------------
# Shared helper — LLM mock builder
# ---------------------------------------------------------------------------

_VALID_LLM_RESPONSE = (
    "a. Biological/Cultural Solutions\n"
    "   - Use neem oil\n"
    "b. Chemical Solutions\n"
    "   - Mancozeb: dosage 2 g/L, PHI 7 days\n"
    "   PPE required: hands gloves, respiratory mask, eye/face goggles, body suit\n"
)


def _build_mock_client(response_text: str = _VALID_LLM_RESPONSE) -> MagicMock:
    """Return a mock openai.OpenAI client that returns *response_text*."""
    mock_choice = MagicMock()
    mock_choice.message.content = response_text

    mock_completion = MagicMock()
    mock_completion.choices = [mock_choice]

    mock_client = MagicMock()
    mock_client.chat.completions.create.return_value = mock_completion
    return mock_client


# ---------------------------------------------------------------------------
# Capturing log handler (re-used for Property 7)
# ---------------------------------------------------------------------------

class _CapturingHandler(logging.Handler):
    """Accumulates log records emitted during a test."""

    def __init__(self) -> None:
        super().__init__()
        self.records: list[logging.LogRecord] = []

    def emit(self, record: logging.LogRecord) -> None:
        self.records.append(record)


# ===========================================================================
# Property 1 — SYSTEM_PROMPTS completeness (Requirements 1.1, 1.2)
# ===========================================================================

# Feature: localized-system-prompts, Property 1: SYSTEM_PROMPTS completeness
@given(lang_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES)))
@settings(max_examples=50)
def test_system_prompts_completeness(lang_code):
    """Validates: Requirements 1.1, 1.2

    For every BCP-47 code in SUPPORTED_LANGUAGE_CODES, SYSTEM_PROMPTS[c] must
    exist, be a str, and have length >= 100 characters.
    """
    assert lang_code in SYSTEM_PROMPTS, (
        f"SYSTEM_PROMPTS is missing an entry for language code {lang_code!r}"
    )
    prompt = SYSTEM_PROMPTS[lang_code]
    assert isinstance(prompt, str), (
        f"SYSTEM_PROMPTS[{lang_code!r}] is not a str, got {type(prompt)}"
    )
    assert len(prompt) >= 100, (
        f"SYSTEM_PROMPTS[{lang_code!r}] is too short: {len(prompt)} chars (minimum 100)"
    )


# ===========================================================================
# Property 2 — Prompt_Loader round-trip consistency (Requirements 1.7, 2.2)
# ===========================================================================

# Feature: localized-system-prompts, Property 2: Prompt_Loader round-trip consistency
@given(lang_code=st.sampled_from(sorted(SYSTEM_PROMPTS.keys())))
@settings(max_examples=50)
def test_prompt_loader_round_trip_consistency(lang_code):
    """Validates: Requirements 1.7, 2.2

    Calling get_system_prompt(c) twice must return identical content and the
    same length, confirming SYSTEM_PROMPTS is static and not mutated between calls.
    """
    first_call = get_system_prompt(lang_code)
    second_call = get_system_prompt(lang_code)
    assert first_call == second_call, (
        f"get_system_prompt({lang_code!r}) returned different content on two calls"
    )
    assert len(first_call) == len(second_call), (
        f"get_system_prompt({lang_code!r}) returned different lengths: "
        f"{len(first_call)} vs {len(second_call)}"
    )


# ===========================================================================
# Property 3 — Fallback for unknown codes (Requirements 2.3, 2.4, 3.5)
# ===========================================================================

# Feature: localized-system-prompts, Property 3: Fallback for unknown codes
@given(unknown_code=st.text().filter(lambda s: s not in SYSTEM_PROMPTS))
@settings(max_examples=50)
def test_fallback_for_unknown_codes(unknown_code):
    """Validates: Requirements 2.3, 2.4, 3.5

    For any string not present as a key in SYSTEM_PROMPTS,
    get_system_prompt(s) must return SYSTEM_PROMPTS["en"] exactly and
    must NOT raise any exception.
    """
    try:
        result = get_system_prompt(unknown_code)
    except Exception as exc:  # noqa: BLE001
        raise AssertionError(
            f"get_system_prompt({unknown_code!r}) raised unexpectedly: {exc}"
        ) from exc

    assert result == SYSTEM_PROMPTS["en"], (
        f"get_system_prompt({unknown_code!r}) did not fall back to English prompt. "
        f"Got {result[:80]!r}..."
    )


# ===========================================================================
# Property 4 — English pass-through identity (Requirements 2.2, 2.6, 5.1)
# ===========================================================================

# Feature: localized-system-prompts, Property 4: English pass-through identity
def test_english_pass_through_identity():
    """Validates: Requirements 2.2, 2.6, 5.1

    get_system_prompt("en") must return the same object as SYSTEM_PROMPTS["en"]
    and be idempotent across multiple calls.
    """
    result_1 = get_system_prompt("en")
    result_2 = get_system_prompt("en")
    # Same object identity — SYSTEM_PROMPTS is a static dict, same reference returned
    assert result_1 is result_2, (
        "get_system_prompt('en') returned different objects on repeated calls; "
        "SYSTEM_PROMPTS must be static."
    )
    assert result_1 == SYSTEM_PROMPTS["en"], (
        "get_system_prompt('en') does not equal SYSTEM_PROMPTS['en']"
    )


# ===========================================================================
# Property 5 — Remedy_Ordering_Rule keyword preservation (Requirements 6.5, 6.6)
# ===========================================================================

# Feature: localized-system-prompts, Property 5: Remedy_Ordering_Rule keyword preservation
@given(lang_code=st.sampled_from(sorted(SYSTEM_PROMPTS.keys())))
@settings(max_examples=50)
def test_remedy_ordering_rule_keyword_preservation(lang_code):
    """Validates: Requirements 6.5, 6.6

    Every entry in SYSTEM_PROMPTS must contain the three English validator
    keywords required by validate_remedy_ordering: 'Biological', 'Cultural',
    and 'Chemical'.
    """
    prompt = SYSTEM_PROMPTS[lang_code]
    assert "Biological" in prompt, (
        f"SYSTEM_PROMPTS[{lang_code!r}] is missing the keyword 'Biological'"
    )
    assert "Cultural" in prompt, (
        f"SYSTEM_PROMPTS[{lang_code!r}] is missing the keyword 'Cultural'"
    )
    assert "Chemical" in prompt, (
        f"SYSTEM_PROMPTS[{lang_code!r}] is missing the keyword 'Chemical'"
    )


# ===========================================================================
# Property 6 — get_ipm_response default language produces English prompt
#              (Requirements 3.3, 4.4)
# ===========================================================================

# Feature: localized-system-prompts, Property 6: get_ipm_response default language produces English prompt
@patch("agri_ipm_chatbot.ipm_engine.openai.OpenAI")
@patch("agri_ipm_chatbot.ipm_engine.config")
def test_get_ipm_response_default_language_uses_english_prompt(mock_config, mock_openai_cls):
    """Validates: Requirements 3.3, 4.4

    When get_ipm_response is called without a language_code argument,
    the system message at index 0 must equal get_system_prompt("en").
    """
    mock_config.LLM_API_KEY = "fake_llm_key"
    mock_config.LLM_API_ENDPOINT = "http://localhost:8000/v1"
    mock_config.LLM_MODEL_NAME = "test-model"

    mock_client = _build_mock_client()
    mock_openai_cls.return_value = mock_client

    get_ipm_response("My crop has spots.", [], timeout_seconds=5)

    call_args = mock_client.chat.completions.create.call_args
    messages = call_args.kwargs.get("messages") or call_args.args[0]

    assert messages[0]["role"] == "system", (
        f"First message role should be 'system', got {messages[0]['role']!r}"
    )
    assert messages[0]["content"] == get_system_prompt("en"), (
        "System message content does not match get_system_prompt('en') when "
        "language_code is omitted (should default to English)"
    )


# ===========================================================================
# Property 7 — No prompt content in log output (Requirement 7.2)
# ===========================================================================

# Feature: localized-system-prompts, Property 7: No prompt content in log output
@given(lang_code=st.sampled_from(sorted(SYSTEM_PROMPTS.keys())))
@settings(max_examples=50)
def test_no_prompt_content_in_log_output(lang_code):
    """Validates: Requirement 7.2

    After get_ipm_response completes using language_code=c, no captured log
    record at any level must contain a substring of length >= 50 that appears
    verbatim in SYSTEM_PROMPTS[c].
    """
    prompt = SYSTEM_PROMPTS[lang_code]

    handler = _CapturingHandler()
    handler.setLevel(logging.DEBUG)
    root_logger = logging.getLogger()
    root_logger.addHandler(handler)

    try:
        with patch("agri_ipm_chatbot.ipm_engine.openai.OpenAI") as mock_openai_cls, \
             patch("agri_ipm_chatbot.ipm_engine.config") as mock_config:
            mock_config.LLM_API_KEY = "fake_llm_key"
            mock_config.LLM_API_ENDPOINT = "http://localhost:8000/v1"
            mock_config.LLM_MODEL_NAME = "test-model"
            mock_openai_cls.return_value = _build_mock_client()

            get_ipm_response(
                "My crop has spots.",
                [],
                timeout_seconds=5,
                language_code=lang_code,
            )
    finally:
        root_logger.removeHandler(handler)

    # Extract all 50-char windows from the prompt
    window_size = 50
    for record in handler.records:
        log_msg = record.getMessage()
        for i in range(len(prompt) - window_size + 1):
            window = prompt[i:i + window_size]
            assert window not in log_msg, (
                f"Log record for language {lang_code!r} contains a 50-char "
                f"substring from the system prompt: {window!r}"
            )


# ===========================================================================
# Property 8 — SYSTEM_PROMPTS and SUPPORTED_LANGUAGE_CODES key sets are equal
#              (Requirements 1.2, 8.1)
# ===========================================================================

# Feature: localized-system-prompts, Property 8: SYSTEM_PROMPTS and SUPPORTED_LANGUAGE_CODES key sets are equal
def test_system_prompts_key_set_equals_supported_language_codes():
    """Validates: Requirements 1.2, 8.1

    set(SYSTEM_PROMPTS.keys()) must equal SUPPORTED_LANGUAGE_CODES exactly —
    no extra codes in one and not the other.
    """
    prompts_keys = set(SYSTEM_PROMPTS.keys())
    assert prompts_keys == SUPPORTED_LANGUAGE_CODES, (
        f"SYSTEM_PROMPTS key set does not match SUPPORTED_LANGUAGE_CODES.\n"
        f"Extra in SYSTEM_PROMPTS: {sorted(prompts_keys - SUPPORTED_LANGUAGE_CODES)}\n"
        f"Missing from SYSTEM_PROMPTS: {sorted(SUPPORTED_LANGUAGE_CODES - prompts_keys)}"
    )


# ===========================================================================
# Property 9 — Structural section presence for all languages
#              (Requirements 6.1, 6.2, 6.3, 6.4)
# ===========================================================================

# Feature: localized-system-prompts, Property 9: Structural section presence for all languages
@given(lang_code=st.sampled_from(sorted(SYSTEM_PROMPTS.keys())))
@settings(max_examples=50)
def test_structural_section_presence(lang_code):
    """Validates: Requirements 6.1, 6.2, 6.3, 6.4

    For every language code, SYSTEM_PROMPTS[c] must:
    - Have length >= 60% of the English prompt length (natural translation variation)
    - Contain 'Biological', 'Cultural', and 'Chemical' as required structural markers
    """
    prompt = SYSTEM_PROMPTS[lang_code]
    en_prompt = SYSTEM_PROMPTS["en"]
    min_length = len(en_prompt) * 0.6

    assert len(prompt) >= min_length, (
        f"SYSTEM_PROMPTS[{lang_code!r}] length ({len(prompt)}) is below 60% of "
        f"English prompt length ({len(en_prompt)}). Minimum expected: {min_length:.0f}"
    )
    assert "Biological" in prompt, (
        f"SYSTEM_PROMPTS[{lang_code!r}] is missing structural marker 'Biological'"
    )
    assert "Cultural" in prompt, (
        f"SYSTEM_PROMPTS[{lang_code!r}] is missing structural marker 'Cultural'"
    )
    assert "Chemical" in prompt, (
        f"SYSTEM_PROMPTS[{lang_code!r}] is missing structural marker 'Chemical'"
    )


# ===========================================================================
# Property 10 — app.py pipeline language consistency
#               (Requirements 4.1, 4.3, 4.5)
# ===========================================================================

# Feature: localized-system-prompts, Property 10: app.py pipeline language consistency
def test_pipeline_language_consistency():
    """Validates: Requirements 4.1, 4.3, 4.5

    For each language code in SUPPORTED_LANGUAGE_CODES, the value resolved by
    get_session_language({"session_language_code": c}) must equal c exactly.
    This validates that the lang_code resolved by get_session_language matches
    what would be passed as language_code to get_ipm_response.
    """
    for lang_code in SUPPORTED_LANGUAGE_CODES:
        mock_session_state = {"session_language_code": lang_code}
        resolved = get_session_language(mock_session_state)
        assert resolved == lang_code, (
            f"get_session_language returned {resolved!r} for session_language_code={lang_code!r}; "
            f"expected {lang_code!r}. This would cause a language mismatch in the "
            f"get_ipm_response call in app.py."
        )
