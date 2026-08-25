"""Unit tests for translation.py — language detection and translation pipeline.

Covers:
  - DetectionResult dataclass
  - Exception hierarchy
  - SUPPORTED_LANGUAGE_CODES membership
  - detect_language(): confidence threshold, unsupported code, timeout
  - translate_to_english(): passthrough for "en", timeout
  - translate_from_english(): passthrough for "en", timeout
  - get_or_detect_session_language(): session caching, first-message detection
"""

from __future__ import annotations

import concurrent.futures
from unittest.mock import MagicMock, patch

import pytest

# ---------------------------------------------------------------------------
# We must patch config BEFORE importing translation so that config.load_config()
# does not try to read a real .env file during tests.
# ---------------------------------------------------------------------------
import sys
import types

# Build a minimal fake config module so translation.py imports cleanly.
_fake_config = types.ModuleType("config")
_fake_config.TRANSLATION_API_KEY = "test-api-key"
_fake_config.TRANSLATION_API_ENDPOINT = "https://fake-translation-api.example.com"
sys.modules["config"] = _fake_config

import agri_ipm_chatbot.translation as translation  # noqa: E402  (import after mock)
from agri_ipm_chatbot.translation import (  # noqa: E402
    SUPPORTED_LANGUAGE_CODES,
    LOCALIZATION,
    SESSION_LANGUAGE_KEY,
    DetectionResult,
    TranslationError,
    TranslationTimeoutError,
    UndetectableLanguageError,
    UnsupportedLanguageError,
    detect_language,
    get_or_detect_session_language,
    get_ui_label,
    translate_from_english,
    translate_to_english,
)


# ===========================================================================
# Data class tests
# ===========================================================================


class TestDetectionResult:
    def test_fields_are_accessible(self):
        dr = DetectionResult(language_code="hi", confidence=0.95)
        assert dr.language_code == "hi"
        assert dr.confidence == 0.95

    def test_default_equality(self):
        assert DetectionResult("en", 1.0) == DetectionResult("en", 1.0)

    def test_different_instances_are_not_equal(self):
        assert DetectionResult("hi", 0.9) != DetectionResult("ta", 0.9)


# ===========================================================================
# Exception hierarchy tests
# ===========================================================================


class TestExceptionHierarchy:
    def test_translation_error_is_base_exception(self):
        assert issubclass(TranslationError, Exception)

    def test_undetectable_language_error_is_translation_error(self):
        assert issubclass(UndetectableLanguageError, TranslationError)

    def test_unsupported_language_error_is_translation_error(self):
        assert issubclass(UnsupportedLanguageError, TranslationError)

    def test_translation_timeout_error_is_translation_error(self):
        assert issubclass(TranslationTimeoutError, TranslationError)

    def test_errors_can_be_raised_and_caught_as_base(self):
        with pytest.raises(TranslationError):
            raise UndetectableLanguageError("low confidence")

    def test_errors_carry_message(self):
        exc = UnsupportedLanguageError("xyz is not supported")
        assert "xyz" in str(exc)


# ===========================================================================
# SUPPORTED_LANGUAGE_CODES tests
# ===========================================================================


class TestSupportedLanguageCodes:
    def test_is_frozenset(self):
        assert isinstance(SUPPORTED_LANGUAGE_CODES, frozenset)

    def test_contains_exactly_17_codes(self):
        assert len(SUPPORTED_LANGUAGE_CODES) == 17

    def test_english_is_included(self):
        assert "en" in SUPPORTED_LANGUAGE_CODES

    @pytest.mark.parametrize(
        "code",
        ["en", "hi", "bn", "te", "mr", "ta", "ur", "gu", "kn", "or",
         "ml", "pa", "as", "kok", "ne", "ks", "sa"],
    )
    def test_all_17_codes_present(self, code):
        assert code in SUPPORTED_LANGUAGE_CODES

    def test_new_codes_present_and_old_codes_absent(self):
        assert "kok" in SUPPORTED_LANGUAGE_CODES
        assert "ne" in SUPPORTED_LANGUAGE_CODES
        assert "sa" in SUPPORTED_LANGUAGE_CODES
        assert "mai" not in SUPPORTED_LANGUAGE_CODES
        assert "sat" not in SUPPORTED_LANGUAGE_CODES
        assert "sd" not in SUPPORTED_LANGUAGE_CODES

    def test_unknown_code_not_included(self):
        assert "xx" not in SUPPORTED_LANGUAGE_CODES

    def test_is_immutable(self):
        with pytest.raises(AttributeError):
            SUPPORTED_LANGUAGE_CODES.add("zz")  # type: ignore[attr-defined]


# ===========================================================================
# detect_language() tests
# ===========================================================================


def _make_detect_result(language_code: str, confidence: float) -> DetectionResult:
    """Helper — returns a DetectionResult as the mocked API would."""
    return DetectionResult(language_code=language_code, confidence=confidence)


class TestDetectLanguage:
    # ------------------------------------------------------------------
    # Confidence threshold boundary (Req 1.3)
    # ------------------------------------------------------------------

    def test_confidence_exactly_0_80_is_accepted(self):
        with patch.object(translation, "_detect_language_api",
                          return_value=_make_detect_result("hi", 0.80)):
            result = detect_language("कुछ पाठ")
        assert result.language_code == "hi"
        assert result.confidence == 0.80

    def test_confidence_just_below_0_80_raises_undetectable(self):
        with patch.object(translation, "_detect_language_api",
                          return_value=_make_detect_result("hi", 0.7999)):
            with pytest.raises(UndetectableLanguageError):
                detect_language("???")

    def test_confidence_zero_raises_undetectable(self):
        with patch.object(translation, "_detect_language_api",
                          return_value=_make_detect_result("hi", 0.0)):
            with pytest.raises(UndetectableLanguageError):
                detect_language("???")

    def test_confidence_above_threshold_does_not_raise(self):
        with patch.object(translation, "_detect_language_api",
                          return_value=_make_detect_result("ta", 0.99)):
            result = detect_language("வணக்கம்")
        assert result.language_code == "ta"

    # ------------------------------------------------------------------
    # Unsupported language gate (Req 1.4)
    # ------------------------------------------------------------------

    def test_unsupported_language_code_raises(self):
        with patch.object(translation, "_detect_language_api",
                          return_value=_make_detect_result("xx", 0.95)):
            with pytest.raises(UnsupportedLanguageError):
                detect_language("some text")

    def test_unsupported_language_error_message_contains_code(self):
        with patch.object(translation, "_detect_language_api",
                          return_value=_make_detect_result("zz", 0.95)):
            with pytest.raises(UnsupportedLanguageError, match="zz"):
                detect_language("some text")

    @pytest.mark.parametrize("code", list(SUPPORTED_LANGUAGE_CODES))
    def test_every_supported_code_is_accepted(self, code):
        with patch.object(translation, "_detect_language_api",
                          return_value=_make_detect_result(code, 0.90)):
            result = detect_language("hello")
        assert result.language_code == code

    # ------------------------------------------------------------------
    # Timeout (Req 1.2)
    # ------------------------------------------------------------------

    def test_api_timeout_raises_translation_timeout_error(self):
        def slow_detect(_text):
            raise concurrent.futures.TimeoutError()

        with patch.object(translation, "_call_with_timeout",
                          side_effect=TranslationTimeoutError("timed out")):
            with pytest.raises(TranslationTimeoutError):
                detect_language("any text")

    # ------------------------------------------------------------------
    # Return value
    # ------------------------------------------------------------------

    def test_returns_detection_result_instance(self):
        with patch.object(translation, "_detect_language_api",
                          return_value=_make_detect_result("bn", 0.88)):
            result = detect_language("কিছু বাংলা")
        assert isinstance(result, DetectionResult)


# ===========================================================================
# translate_to_english() tests
# ===========================================================================


class TestTranslateToEnglish:
    # ------------------------------------------------------------------
    # Passthrough for English (Req 1.5)
    # ------------------------------------------------------------------

    def test_english_source_returns_text_unchanged(self):
        text = "Hello, my crops are wilting."
        assert translate_to_english(text, "en") == text

    def test_english_source_does_not_call_api(self):
        with patch.object(translation, "_call_with_timeout") as mock_call:
            translate_to_english("no call expected", "en")
        mock_call.assert_not_called()

    # ------------------------------------------------------------------
    # Non-English source calls API
    # ------------------------------------------------------------------

    def test_non_english_calls_translate_api(self):
        with patch.object(translation, "TRANSLATION_API_AVAILABLE", True):
            with patch.object(translation, "_call_with_timeout",
                              return_value="My crops are wilting.") as mock_call:
                result = translate_to_english("मेरी फसल मुरझा रही है।", "hi")
        mock_call.assert_called_once()
        assert result == "My crops are wilting."

    # ------------------------------------------------------------------
    # Timeout (Req 1.5)
    # ------------------------------------------------------------------

    def test_timeout_raises_translation_timeout_error(self):
        with patch.object(translation, "TRANSLATION_API_AVAILABLE", True):
            with patch.object(translation, "_call_with_timeout",
                              side_effect=TranslationTimeoutError("timed out")):
                with pytest.raises(TranslationTimeoutError):
                    translate_to_english("कुछ पाठ", "hi")


# ===========================================================================
# translate_from_english() tests
# ===========================================================================


class TestTranslateFromEnglish:
    # ------------------------------------------------------------------
    # Passthrough for English (Req 1.6)
    # ------------------------------------------------------------------

    def test_english_target_returns_text_unchanged(self):
        text = "Apply neem oil every 7 days."
        assert translate_from_english(text, "en") == text

    def test_english_target_does_not_call_api(self):
        with patch.object(translation, "_call_with_timeout") as mock_call:
            translate_from_english("no call expected", "en")
        mock_call.assert_not_called()

    # ------------------------------------------------------------------
    # Non-English target calls API
    # ------------------------------------------------------------------

    def test_non_english_calls_translate_api(self):
        with patch.object(translation, "TRANSLATION_API_AVAILABLE", True):
            with patch.object(translation, "_call_with_timeout",
                              return_value="नीम का तेल हर 7 दिन में लगाएं।") as mock_call:
                result = translate_from_english("Apply neem oil every 7 days.", "hi")
        mock_call.assert_called_once()
        assert "नीम" in result

    # ------------------------------------------------------------------
    # Timeout (Req 1.6)
    # ------------------------------------------------------------------

    def test_timeout_raises_translation_timeout_error(self):
        with patch.object(translation, "TRANSLATION_API_AVAILABLE", True):
            with patch.object(translation, "_call_with_timeout",
                              side_effect=TranslationTimeoutError("timed out")):
                with pytest.raises(TranslationTimeoutError):
                    translate_from_english("Some advice.", "ta")


# ===========================================================================
# get_ui_label() tests — Requirements 2.4, 2.6, 6.8, 6.9
# ===========================================================================


class TestGetUiLabel:
    # ------------------------------------------------------------------
    # Happy path: known lang_code and known key
    # ------------------------------------------------------------------

    def test_returns_native_string_for_known_lang_and_key(self):
        result = get_ui_label("hi", "sidebar_label")
        assert result == "हिन्दी"

    def test_english_lang_returns_english_string(self):
        result = get_ui_label("en", "page_title")
        assert result == "Agricultural IPM Advisor"

    def test_returns_correct_value_for_all_supported_codes(self):
        for code in SUPPORTED_LANGUAGE_CODES:
            result = get_ui_label(code, "sidebar_label")
            assert isinstance(result, str)
            assert len(result) > 0

    def test_returns_correct_value_for_all_required_keys(self):
        required_keys = [
            "page_title", "input_placeholder", "send_button", "chatbot_header",
            "farmer_label", "spinner_text", "error_language_undetectable",
            "error_language_unsupported", "error_translation_timeout",
            "error_llm_timeout", "error_history_display", "sidebar_label",
        ]
        for key in required_keys:
            result = get_ui_label("en", key)
            assert isinstance(result, str)
            assert len(result) > 0

    # ------------------------------------------------------------------
    # Fallback step 2: unknown lang_code falls through to English (Req 2.6, 6.8)
    # ------------------------------------------------------------------

    def test_unknown_lang_code_returns_english_fallback(self):
        result = get_ui_label("xx", "page_title")
        assert result == LOCALIZATION["en"]["page_title"]

    def test_empty_lang_code_returns_english_fallback(self):
        result = get_ui_label("", "send_button")
        assert result == LOCALIZATION["en"]["send_button"]

    def test_none_lang_code_returns_english_fallback(self):
        result = get_ui_label(None, "farmer_label")  # type: ignore[arg-type]
        assert result == LOCALIZATION["en"]["farmer_label"]

    def test_unsupported_code_returns_english_string_not_empty(self):
        result = get_ui_label("zz", "spinner_text")
        assert result == LOCALIZATION["en"]["spinner_text"]

    # ------------------------------------------------------------------
    # Fallback step 2: missing key falls through to English (Req 2.4, 6.9)
    # ------------------------------------------------------------------

    def test_missing_key_for_known_lang_returns_english_fallback(self):
        # Use a key not in any LOCALIZATION entry
        result = get_ui_label("hi", "nonexistent_key_xyz")
        assert result == LOCALIZATION["en"].get("nonexistent_key_xyz", "")

    def test_missing_key_for_english_also_falls_through(self):
        result = get_ui_label("en", "nonexistent_key_xyz")
        assert result == ""

    # ------------------------------------------------------------------
    # Fallback step 3: key absent from English → empty string (Req 2.4)
    # ------------------------------------------------------------------

    def test_key_absent_from_both_lang_and_english_returns_empty_string(self):
        result = get_ui_label("hi", "totally_unknown_key")
        assert result == ""

    def test_key_absent_from_unknown_lang_and_english_returns_empty_string(self):
        result = get_ui_label("xx", "totally_unknown_key")
        assert result == ""

    # ------------------------------------------------------------------
    # Never raises — any combination of inputs (Req 2.6, 6.8, 6.9)
    # ------------------------------------------------------------------

    def test_does_not_raise_for_unknown_lang_and_unknown_key(self):
        # Must not raise regardless of inputs
        try:
            result = get_ui_label("zz", "not_a_real_key")
        except Exception as exc:  # noqa: BLE001
            pytest.fail(f"get_ui_label raised unexpectedly: {exc}")
        assert result == ""

    def test_does_not_raise_for_none_key(self):
        try:
            result = get_ui_label("en", None)  # type: ignore[arg-type]
        except Exception as exc:  # noqa: BLE001
            pytest.fail(f"get_ui_label raised unexpectedly: {exc}")
        assert result == ""

    def test_does_not_raise_for_integer_key(self):
        try:
            result = get_ui_label("en", 42)  # type: ignore[arg-type]
        except Exception as exc:  # noqa: BLE001
            pytest.fail(f"get_ui_label raised unexpectedly: {exc}")
        assert result == ""

    def test_does_not_raise_for_none_lang_and_none_key(self):
        try:
            result = get_ui_label(None, None)  # type: ignore[arg-type]
        except Exception as exc:  # noqa: BLE001
            pytest.fail(f"get_ui_label raised unexpectedly: {exc}")
        assert result == ""

    # ------------------------------------------------------------------
    # Return type is always str
    # ------------------------------------------------------------------

    def test_always_returns_str_on_valid_input(self):
        result = get_ui_label("ta", "chatbot_header")
        assert isinstance(result, str)

    def test_always_returns_str_on_unknown_lang(self):
        result = get_ui_label("xx", "page_title")
        assert isinstance(result, str)

    def test_always_returns_str_on_unknown_key(self):
        result = get_ui_label("hi", "unknown_key")
        assert isinstance(result, str)

    def test_always_returns_str_on_both_unknown(self):
        result = get_ui_label("zz", "unknown_key")
        assert isinstance(result, str)


# ===========================================================================
# get_or_detect_session_language() tests
# ===========================================================================


class TestGetOrDetectSessionLanguage:
    # ------------------------------------------------------------------
    # First message: detection is called and result is cached (Req 1.7)
    # ------------------------------------------------------------------

    def test_first_message_calls_detect_and_stores_result(self):
        session_state: dict = {}
        with patch.object(translation, "detect_language",
                          return_value=DetectionResult("hi", 0.92)) as mock_detect:
            lang = get_or_detect_session_language("कुछ पाठ", session_state)

        mock_detect.assert_called_once_with("कुछ पाठ")
        assert lang == "hi"
        assert session_state[SESSION_LANGUAGE_KEY] == "hi"

    def test_first_message_returns_detected_language_code(self):
        session_state: dict = {}
        with patch.object(translation, "detect_language",
                          return_value=DetectionResult("ta", 0.88)):
            lang = get_or_detect_session_language("வணக்கம்", session_state)
        assert lang == "ta"

    # ------------------------------------------------------------------
    # Subsequent messages: detection is NOT called again (Req 1.7)
    # ------------------------------------------------------------------

    def test_subsequent_message_skips_detection(self):
        session_state: dict = {SESSION_LANGUAGE_KEY: "bn"}
        with patch.object(translation, "detect_language") as mock_detect:
            lang = get_or_detect_session_language("কিছু বাংলা", session_state)

        mock_detect.assert_not_called()
        assert lang == "bn"

    def test_subsequent_message_returns_cached_language_code(self):
        session_state: dict = {SESSION_LANGUAGE_KEY: "mr"}
        lang = get_or_detect_session_language("काहीतरी मजकूर", session_state)
        assert lang == "mr"

    def test_session_state_is_unchanged_after_second_call(self):
        session_state: dict = {SESSION_LANGUAGE_KEY: "gu"}
        get_or_detect_session_language("કંઈ", session_state)
        assert session_state[SESSION_LANGUAGE_KEY] == "gu"

    def test_n_messages_calls_detect_exactly_once(self):
        session_state: dict = {}
        with patch.object(translation, "detect_language",
                          return_value=DetectionResult("kn", 0.91)) as mock_detect:
            for _ in range(5):
                get_or_detect_session_language("ಕನ್ನಡ", session_state)

        assert mock_detect.call_count == 1

    # ------------------------------------------------------------------
    # Error propagation
    # ------------------------------------------------------------------

    def test_undetectable_language_propagates(self):
        session_state: dict = {}
        with patch.object(translation, "detect_language",
                          side_effect=UndetectableLanguageError("low confidence")):
            with pytest.raises(UndetectableLanguageError):
                get_or_detect_session_language("???", session_state)

    def test_unsupported_language_propagates(self):
        session_state: dict = {}
        with patch.object(translation, "detect_language",
                          side_effect=UnsupportedLanguageError("not supported")):
            with pytest.raises(UnsupportedLanguageError):
                get_or_detect_session_language("xyz", session_state)

    def test_timeout_propagates(self):
        session_state: dict = {}
        with patch.object(translation, "detect_language",
                          side_effect=TranslationTimeoutError("timed out")):
            with pytest.raises(TranslationTimeoutError):
                get_or_detect_session_language("any text", session_state)

    def test_undetectable_error_does_not_cache_language(self):
        """If detection fails, session_state must NOT be partially updated."""
        session_state: dict = {}
        with patch.object(translation, "detect_language",
                          side_effect=UndetectableLanguageError("low confidence")):
            with pytest.raises(UndetectableLanguageError):
                get_or_detect_session_language("???", session_state)

        assert SESSION_LANGUAGE_KEY not in session_state
