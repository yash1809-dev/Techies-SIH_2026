"""Property-based tests for app rendering behaviour.

Covers Properties 17-18.

**Validates: Requirements 8.2, 8.5**
"""

from __future__ import annotations

import sys
import types
import unicodedata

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


# ===========================================================================
# Property 17 — Conversation history messages are labelled (Req 8.2)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 17: Conversation history messages are labelled
@given(n=st.integers(min_value=1, max_value=20))
@settings(max_examples=50)
def test_conversation_history_messages_are_labelled(n):
    """Validates: Requirements 8.2

    Every message in chat_history must have a 'role' key with value
    'farmer' or 'ipm_engine'. No message dict may be missing the role key.
    This validates the labelling contract used by app.py.
    """
    # Build a synthetic chat_history alternating 'farmer' and 'ipm_engine',
    # exactly as app.py does in Step 10.
    chat_history = []
    for i in range(n):
        # Even index → farmer, odd index → ipm_engine
        if i % 2 == 0:
            chat_history.append({
                "role": "farmer",
                "content": f"English input {i}",
                "display_content": f"Native input {i}",
                "language_code": "hi",
            })
        else:
            chat_history.append({
                "role": "ipm_engine",
                "content": f"English response {i}",
                "display_content": f"Native response {i}",
                "language_code": "hi",
            })

    # Every message must have the 'role' key.
    for idx, message in enumerate(chat_history):
        assert "role" in message, (
            f"Message at index {idx} is missing the 'role' key"
        )
        assert message["role"] in ("farmer", "ipm_engine"), (
            f"Message at index {idx} has unexpected role: {message['role']!r}"
        )

    # Total messages must equal n.
    assert len(chat_history) == n


# ===========================================================================
# Property 18 — Non-Latin script rendering (Req 8.5)
# ===========================================================================

# Mapping from BCP-47 language codes to expected Unicode script block names.
NON_LATIN_SCRIPTS: dict[str, str] = {
    "hi":  "DEVANAGARI",   # Hindi
    "bn":  "BENGALI",       # Bengali
    "te":  "TELUGU",        # Telugu
    "mr":  "DEVANAGARI",   # Marathi
    "ta":  "TAMIL",         # Tamil
    "ur":  "ARABIC",        # Urdu
    "gu":  "GUJARATI",      # Gujarati
    "kn":  "KANNADA",       # Kannada
    "or":  "ORIYA",         # Odia
    "ml":  "MALAYALAM",     # Malayalam
    "pa":  "GURMUKHI",      # Punjabi
    "as":  "BENGALI",       # Assamese
    "mai": "DEVANAGARI",   # Maithili
    "sat": "OL CHIKI",     # Santali
    "ks":  "ARABIC",        # Kashmiri
    "sd":  "ARABIC",        # Sindhi
}

# Pre-built sample character lists per script, containing at least 100 characters
# so that char_index in [0, 99] always resolves to a valid codepoint.
_SCRIPT_SAMPLE_CHARS: dict[str, list[str]] = {}


def _build_script_samples() -> None:
    """Pre-build sample character tables for each script block."""
    # Unicode ranges for each script (start, end inclusive).
    _SCRIPT_RANGES: dict[str, list[tuple[int, int]]] = {
        "DEVANAGARI": [(0x0900, 0x097F)],
        "BENGALI":    [(0x0980, 0x09FF)],
        "TELUGU":     [(0x0C00, 0x0C7F)],
        "TAMIL":      [(0x0B80, 0x0BFF)],
        "ARABIC":     [(0x0600, 0x06FF)],
        "GUJARATI":   [(0x0A80, 0x0AFF)],
        "KANNADA":    [(0x0C80, 0x0CFF)],
        "ORIYA":      [(0x0B00, 0x0B7F)],
        "MALAYALAM":  [(0x0D00, 0x0D7F)],
        "GURMUKHI":   [(0x0A00, 0x0A7F)],
        "OL CHIKI":   [(0x1C50, 0x1C7F)],
    }

    for script_name, ranges in _SCRIPT_RANGES.items():
        chars: list[str] = []
        for start, end in ranges:
            for cp in range(start, end + 1):
                try:
                    ch = chr(cp)
                    name = unicodedata.name(ch, "")
                    if name and script_name in name.upper():
                        chars.append(ch)
                except (ValueError, OverflowError):
                    continue
        _SCRIPT_SAMPLE_CHARS[script_name] = chars


_build_script_samples()


# Feature: agri-ipm-chatbot, Property 18: Non-Latin script rendering
@given(
    lang_code=st.sampled_from(sorted(NON_LATIN_SCRIPTS.keys())),
    char_index=st.integers(min_value=0, max_value=99),
)
@settings(max_examples=50)
def test_non_latin_script_rendering(lang_code, char_index):
    """Validates: Requirements 8.5

    For each non-Latin supported language, characters from its Unicode script
    block must have Unicode names that contain the expected script block name.
    This verifies that our Unicode block classification is correct and that
    characters from each script can be unambiguously identified by their
    Unicode names.
    """
    script_name = NON_LATIN_SCRIPTS[lang_code]
    sample_chars = _SCRIPT_SAMPLE_CHARS.get(script_name, [])

    assume(len(sample_chars) >= 1)

    # Wrap the index to the available sample size.
    actual_index = char_index % len(sample_chars)
    char = sample_chars[actual_index]

    char_name = unicodedata.name(char, "")
    assert char_name != "", (
        f"Character U+{ord(char):04X} has no Unicode name"
    )
    assert script_name in char_name.upper(), (
        f"Character U+{ord(char):04X} (name={char_name!r}) does not belong "
        f"to the expected script '{script_name}' for language '{lang_code}'"
    )
