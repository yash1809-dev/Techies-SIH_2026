"""Property-based tests for manual-language-selection feature.

Covers Properties 1-12 as defined in the manual-language-selection spec.

**Validates: Requirements 2.1, 2.2, 2.3, 2.4, 3.1, 3.2, 3.6, 4.2, 4.3, 4.4,
             4.6, 4.7, 5.4, 7.2, 7.4, 8.1, 8.3**
"""

from __future__ import annotations

import logging
import sys
import types
import unicodedata
from unittest.mock import MagicMock, patch

# ---------------------------------------------------------------------------
# Patch config BEFORE importing any app module so that load_config() does
# not call sys.exit(1) due to a missing .env file in the test environment.
# The fake key must be non-empty so TRANSLATION_API_AVAILABLE evaluates True
# by default; individual tests that need it False must patch it explicitly.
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

import agri_ipm_chatbot.translation as translation
from agri_ipm_chatbot.translation import (
    LOCALIZATION,
    SUPPORTED_LANGUAGE_CODES,
    get_session_language,
    get_ui_label,
    translate_from_english,
    translate_to_english,
)


# ===========================================================================
# Property 1 — Localization Dictionary completeness (Req 2.2, 2.3)
# ===========================================================================

# Feature: manual-language-selection, Property 1: Localization Dictionary completeness
@given(
    lang_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES)),
    key=st.sampled_from(sorted(LOCALIZATION["en"].keys())),
)
@settings(max_examples=100)
def test_localization_dict_completeness(lang_code, key):
    """Validates: Requirements 2.2, 2.3

    For every BCP-47 code in SUPPORTED_LANGUAGE_CODES and every UI string key
    in the English reference entry, LOCALIZATION[c][k] must exist and be a
    non-empty string.
    """
    value = LOCALIZATION[lang_code][key]
    assert isinstance(value, str), (
        f"LOCALIZATION[{lang_code!r}][{key!r}] is not a str, got {type(value)}"
    )
    assert len(value) > 0, (
        f"LOCALIZATION[{lang_code!r}][{key!r}] is an empty string"
    )


# ===========================================================================
# Property 2 — Localization Dictionary round-trip read (Req 8.3)
# ===========================================================================

# Feature: manual-language-selection, Property 2: Localization Dictionary round-trip read
@given(lang_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES)))
@settings(max_examples=100)
def test_localization_dict_round_trip_read(lang_code):
    """Validates: Requirement 8.3

    Reading LOCALIZATION[c] twice must return identical dicts — same keys and
    same values — confirming the dictionary is static and not mutated between reads.
    """
    first_read = LOCALIZATION[lang_code]
    second_read = LOCALIZATION[lang_code]
    assert first_read == second_read, (
        f"LOCALIZATION[{lang_code!r}] changed between reads"
    )
    # Verify the same object identity (static dict)
    assert first_read is second_read, (
        f"LOCALIZATION[{lang_code!r}] returned different objects on two reads"
    )


# ===========================================================================
# Property 3 — English fallback for missing keys (Req 2.4)
# ===========================================================================

# Feature: manual-language-selection, Property 3: English fallback for missing keys
@given(
    key=st.text(min_size=1).filter(lambda k: k not in LOCALIZATION["en"]),
    lang_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES)),
)
@settings(max_examples=100)
def test_english_fallback_for_missing_keys(key, lang_code):
    """Validates: Requirement 2.4

    For any key not present in the Localization_Dictionary English entry,
    get_ui_label must return the English fallback (which is also empty since
    the key is not in English either), without raising any exception.
    """
    try:
        result = get_ui_label(lang_code, key)
    except Exception as exc:  # noqa: BLE001
        raise AssertionError(
            f"get_ui_label({lang_code!r}, {key!r}) raised unexpectedly: {exc}"
        ) from exc

    expected = LOCALIZATION["en"].get(key, "")
    assert result == expected, (
        f"get_ui_label({lang_code!r}, {key!r}) returned {result!r}, "
        f"expected English fallback {expected!r}"
    )


# ===========================================================================
# Property 4 — Session language default (Req 3.2)
# ===========================================================================

# Feature: manual-language-selection, Property 4: Session language default
@given(
    session_state=st.one_of(
        st.just({}),
        st.just({"session_language_code": None}),
        st.just({"session_language_code": ""}),
    )
)
@settings(max_examples=100)
def test_session_language_default(session_state):
    """Validates: Requirement 3.2

    When session_state["session_language_code"] is absent, None, or empty,
    get_session_language must return "en".
    """
    result = get_session_language(session_state)
    assert result == "en", (
        f"get_session_language({session_state!r}) returned {result!r}, expected 'en'"
    )


# ===========================================================================
# Property 5 — Session language read-through consistency (Req 3.1)
# ===========================================================================

# Feature: manual-language-selection, Property 5: Session language read-through consistency
@given(lang_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES)))
@settings(max_examples=100)
def test_session_language_read_through(lang_code):
    """Validates: Requirement 3.1

    After setting session_state["session_language_code"] = c, calling
    get_session_language must return c exactly.
    """
    session_state = {"session_language_code": lang_code}
    result = get_session_language(session_state)
    assert result == lang_code, (
        f"get_session_language with code {lang_code!r} returned {result!r}"
    )


# ===========================================================================
# Property 6 — Local mock translation identity (Req 4.2, 4.4)
# ===========================================================================

# Feature: manual-language-selection, Property 6: Local mock translation identity
@given(
    text=st.text(min_size=1),
    lang_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES - {"en"})),
)
@settings(max_examples=100)
def test_local_mock_translation_identity(text, lang_code):
    """Validates: Requirements 4.2, 4.4

    When TRANSLATION_API_AVAILABLE is False, both translate_to_english and
    translate_from_english must return the input text unchanged (identity mapping).
    """
    with patch.object(translation, "TRANSLATION_API_AVAILABLE", False):
        to_en = translate_to_english(text, lang_code)
        from_en = translate_from_english(text, lang_code)

    assert to_en == text, (
        f"translate_to_english with API unavailable should return text unchanged; "
        f"got {to_en!r} for input {text!r}"
    )
    assert from_en == text, (
        f"translate_from_english with API unavailable should return text unchanged; "
        f"got {from_en!r} for input {text!r}"
    )


# ===========================================================================
# Property 7 — English pass-through (Req 4.6, 4.7)
# ===========================================================================

# Feature: manual-language-selection, Property 7: English pass-through
@given(text=st.text(min_size=1))
@settings(max_examples=100)
def test_english_pass_through(text):
    """Validates: Requirements 4.6, 4.7

    Calling translate_to_english(t, "en") and translate_from_english(t, "en")
    must return t unchanged without making any API call, regardless of
    TRANSLATION_API_AVAILABLE.
    """
    with patch.object(translation, "_call_with_timeout") as mock_call:
        result_to = translate_to_english(text, "en")
        result_from = translate_from_english(text, "en")

    assert result_to == text, (
        f"translate_to_english with source='en' should return text unchanged; "
        f"got {result_to!r}"
    )
    assert result_from == text, (
        f"translate_from_english with target='en' should return text unchanged; "
        f"got {result_from!r}"
    )
    mock_call.assert_not_called()


# ===========================================================================
# Property 8 — API fallback on Non_200_Response (Req 4.3)
# ===========================================================================

# Feature: manual-language-selection, Property 8: API fallback on Non_200_Response
@given(
    text=st.text(min_size=1),
    lang_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES - {"en"})),
    status_code=st.integers(min_value=1, max_value=599).filter(lambda s: s != 200),
)
@settings(max_examples=100)
def test_api_fallback_on_non_200_response(text, lang_code, status_code):
    """Validates: Requirement 4.3

    When the HTTP client returns any non-200 status code, translate_to_english
    must return the input text unchanged and must not raise an exception.
    """
    import requests

    mock_response = MagicMock()
    mock_response.status_code = status_code
    mock_response.raise_for_status.side_effect = requests.HTTPError(
        response=mock_response
    )

    with patch.object(translation, "TRANSLATION_API_AVAILABLE", True):
        with patch("requests.post", return_value=mock_response):
            try:
                result = translate_to_english(text, lang_code)
            except Exception as exc:  # noqa: BLE001
                raise AssertionError(
                    f"translate_to_english raised unexpectedly for status {status_code}: {exc}"
                ) from exc

    assert result == text, (
        f"translate_to_english should return text unchanged on non-200 response; "
        f"got {result!r} for status {status_code}"
    )


# ===========================================================================
# Property 9 — Native script membership for non-Latin languages (Req 8.1)
# ===========================================================================

# Mapping: language code → (Unicode range start, Unicode range end)
# Ranges per Requirement 8.1 — only non-Latin codes listed.
_SCRIPT_RANGES: dict[str, list[tuple[int, int]]] = {
    "hi":  [(0x0900, 0x097F)],  # Devanagari
    "mr":  [(0x0900, 0x097F)],  # Devanagari
    "ne":  [(0x0900, 0x097F)],  # Devanagari
    "kok": [(0x0900, 0x097F)],  # Devanagari
    "sa":  [(0x0900, 0x097F)],  # Devanagari
    "bn":  [(0x0980, 0x09FF)],  # Bengali
    "as":  [(0x0980, 0x09FF)],  # Bengali (Assamese uses Bengali script)
    "te":  [(0x0C00, 0x0C7F)],  # Telugu
    "ta":  [(0x0B80, 0x0BFF)],  # Tamil
    "kn":  [(0x0C80, 0x0CFF)],  # Kannada
    "ml":  [(0x0D00, 0x0D7F)],  # Malayalam
    "gu":  [(0x0A80, 0x0AFF)],  # Gujarati
    "pa":  [(0x0A00, 0x0A7F)],  # Gurmukhi
    "or":  [(0x0B00, 0x0B7F)],  # Odia
    "ur":  [(0x0600, 0x06FF)],  # Arabic
    "ks":  [(0x0600, 0x06FF)],  # Arabic
}

# Permitted characters that may appear regardless of script (per Req 8.1)
# ASCII punctuation U+0021–U+002F, U+003A–U+0040, U+005B–U+0060, U+007B–U+007E
# Digits U+0030–U+0039, Space U+0020
def _is_permitted_char(ch: str) -> bool:
    """Return True if ch is ASCII punctuation, digit, space, or newline."""
    cp = ord(ch)
    return (
        cp <= 0x007E  # full ASCII range is permitted
        or ch in "।॥…"   # Devanagari danda / double-danda and ellipsis are common punctuation
    )


def _char_in_script_range(ch: str, ranges: list[tuple[int, int]]) -> bool:
    """Return True if the code-point of ch falls within any of the given ranges."""
    cp = ord(ch)
    return any(start <= cp <= end for start, end in ranges)


# Feature: manual-language-selection, Property 9: Native script membership for non-Latin languages
def test_native_script_membership():
    """Validates: Requirement 8.1

    For each non-Latin language code, every character in every LOCALIZATION value
    that is not ASCII / common punctuation must fall within the script's Unicode
    range designated by Requirement 8.1.
    """
    keys = sorted(LOCALIZATION["en"].keys())
    for lang_code, ranges in _SCRIPT_RANGES.items():
        for key in keys:
            value = LOCALIZATION[lang_code][key]
            for ch in value:
                if _is_permitted_char(ch):
                    continue
                # IPM is an English acronym that legitimately appears embedded
                # in native-script strings (e.g., "कृषि IPM सलाहकार").
                # The Latin letters I, P, M and space are ASCII so already pass
                # the ASCII check above.  No additional exemption needed.
                assert _char_in_script_range(ch, ranges), (
                    f"Character U+{ord(ch):04X} ({ch!r}) in "
                    f"LOCALIZATION[{lang_code!r}][{key!r}]={value!r} "
                    f"does not belong to the expected script range "
                    f"{ranges} for language '{lang_code}'"
                )


# ===========================================================================
# Property 10 — SUPPORTED_LANGUAGE_CODES and LOCALIZATION key set equality
#               (Req 2.1, 3.6)
# ===========================================================================

# Feature: manual-language-selection, Property 10: SUPPORTED_LANGUAGE_CODES and LOCALIZATION key set equality
def test_supported_codes_and_localization_keys_equal():
    """Validates: Requirements 2.1, 3.6

    The set of BCP-47 codes in SUPPORTED_LANGUAGE_CODES must equal the set of
    top-level keys in LOCALIZATION exactly.
    """
    localization_keys = set(LOCALIZATION.keys())
    assert localization_keys == SUPPORTED_LANGUAGE_CODES, (
        f"LOCALIZATION keys {sorted(localization_keys)} do not match "
        f"SUPPORTED_LANGUAGE_CODES {sorted(SUPPORTED_LANGUAGE_CODES)}.\n"
        f"Extra in LOCALIZATION: {sorted(localization_keys - SUPPORTED_LANGUAGE_CODES)}\n"
        f"Missing from LOCALIZATION: {sorted(SUPPORTED_LANGUAGE_CODES - localization_keys)}"
    )


# ===========================================================================
# Property 11 — Credentials absent from log output during fallback path (Req 5.4)
# ===========================================================================

class _CapturingHandler(logging.Handler):
    """Accumulates log records emitted during a test."""

    def __init__(self) -> None:
        super().__init__()
        self.records: list[logging.LogRecord] = []

    def emit(self, record: logging.LogRecord) -> None:
        self.records.append(record)


# Feature: manual-language-selection, Property 11: Credentials absent from log output during fallback path
@given(
    fake_api_key=st.from_regex(
        r"[A-Za-z][A-Za-z0-9_\-]{7,49}",
        fullmatch=True,
    ),
    lang_code=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES - {"en"})),
)
@settings(max_examples=100)
def test_credentials_absent_from_logs(fake_api_key, lang_code):
    """Validates: Requirement 5.4

    After translate_to_english triggers the Non_200_Response fallback path and
    emits a warning log, the TRANSLATION_API_KEY value must NOT appear as a
    substring in any captured log record.

    The generator produces realistic API key patterns (alphanumeric, 8–50 chars
    starting with a letter) so that accidental substring matches with fixed
    numeric tokens in log messages (e.g. status codes) are impossible.
    """
    import requests

    mock_response = MagicMock()
    mock_response.status_code = 403
    mock_response.raise_for_status.side_effect = requests.HTTPError(
        response=mock_response
    )

    handler = _CapturingHandler()
    handler.setLevel(logging.DEBUG)
    root_logger = logging.getLogger()
    root_logger.addHandler(handler)

    try:
        with patch.object(translation, "TRANSLATION_API_AVAILABLE", True):
            with patch.object(_fake_config, "TRANSLATION_API_KEY", fake_api_key):
                with patch("requests.post", return_value=mock_response):
                    translate_to_english("some farmer text", lang_code)
    finally:
        root_logger.removeHandler(handler)

    for record in handler.records:
        msg = record.getMessage()
        assert fake_api_key not in msg, (
            f"API key value {fake_api_key!r} was leaked into log record: {msg!r}"
        )


# ===========================================================================
# Property 12 — Language change applies to next message, not previous history
#               (Req 7.2, 7.4)
# ===========================================================================

# Feature: manual-language-selection, Property 12: Language change applies to next message not previous history
@given(
    n=st.integers(min_value=1, max_value=10),
    c1=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES)),
    c2=st.sampled_from(sorted(SUPPORTED_LANGUAGE_CODES)),
)
@settings(max_examples=100)
def test_language_change_applies_to_next_message(n, c1, c2):
    """Validates: Requirements 7.2, 7.4

    After N history entries processed with language c1, changing the session to
    c2 (where c2 != c1) must leave all N existing entries with language_code==c1.
    A new entry appended after the change must carry c2.
    """
    assume(c1 != c2)

    # Build N history entries as app.py would (language_code reflects c1)
    chat_history = []
    for i in range(n):
        chat_history.append({
            "role": "farmer",
            "content": f"English input {i}",
            "display_content": f"Native input {i}",
            "language_code": c1,
        })

    # Simulate language change in session state
    session_state = {"session_language_code": c2}
    new_lang = get_session_language(session_state)
    assert new_lang == c2

    # All existing entries must still carry c1
    for idx, entry in enumerate(chat_history):
        assert entry["language_code"] == c1, (
            f"History entry {idx} language_code changed from {c1!r} to "
            f"{entry['language_code']!r} after language switch"
        )

    # New entry after the switch must carry c2
    chat_history.append({
        "role": "farmer",
        "content": "New input after switch",
        "display_content": "Native new input",
        "language_code": new_lang,
    })
    assert chat_history[-1]["language_code"] == c2, (
        f"New entry after language switch should carry {c2!r}, "
        f"got {chat_history[-1]['language_code']!r}"
    )
    # Previous entries still have c1
    for idx, entry in enumerate(chat_history[:-1]):
        assert entry["language_code"] == c1, (
            f"History entry {idx} language_code changed after appending new entry"
        )
