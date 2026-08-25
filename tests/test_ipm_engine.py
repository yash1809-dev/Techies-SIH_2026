"""Unit tests for ipm_engine.py — LLM-backed IPM advisory engine."""

from unittest.mock import MagicMock, patch

import openai
import pytest


# ---------------------------------------------------------------------------
# Helpers — mock config before ipm_engine is imported so load_config() does
# not trigger sys.exit(1) due to a missing .env in CI environments.
# ---------------------------------------------------------------------------


def _make_mock_config():
    """Return a module-level mock with the expected config attributes."""
    mock_cfg = MagicMock()
    mock_cfg.LLM_API_KEY = "test-api-key"
    mock_cfg.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_cfg.LLM_MODEL_NAME = "gpt-4o-mini"
    return mock_cfg


# We patch 'config' in ipm_engine's namespace for every test that touches
# the LLM client path.  Tests that only inspect module-level constants
# (SYSTEM_PROMPT) or pure functions (validate_remedy_ordering) don't need
# the patch.

import sys
import types

# Inject a lightweight fake config so ipm_engine and translation can be imported safely.
_fake_config = types.ModuleType("config")
_fake_config.LLM_API_KEY = "test-api-key"
_fake_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
_fake_config.LLM_MODEL_NAME = "gpt-4o-mini"
_fake_config.TRANSLATION_API_KEY = ""
_fake_config.TRANSLATION_API_ENDPOINT = "https://translation.example.com"
sys.modules.setdefault("config", _fake_config)

from ipm_engine import (  # noqa: E402  (after sys.modules patch)
    SYSTEM_PROMPTS,
    LLMAPIError,
    LLMTimeoutError,
    _ORDERING_DISCLAIMER,
    get_ipm_response,
    get_system_prompt,
    validate_remedy_ordering,
)


# ---------------------------------------------------------------------------
# 1. System prompt contains mandatory scope keywords
# ---------------------------------------------------------------------------


def test_system_prompt_contains_crop_disease():
    assert "crop disease" in SYSTEM_PROMPTS["en"].lower()


def test_system_prompt_contains_pest():
    assert "pest" in SYSTEM_PROMPTS["en"].lower()


def test_system_prompt_contains_safe_agricultural_input():
    assert "safe agricultural input" in SYSTEM_PROMPTS["en"].lower()


def test_system_prompt_contains_out_of_scope_refusal():
    assert "I can only assist with agricultural IPM topics." in get_system_prompt("en")


def test_system_prompt_contains_clarification_rule():
    assert "clarification" in SYSTEM_PROMPTS["en"].lower() or "clarifying" in SYSTEM_PROMPTS["en"].lower()


def test_system_prompt_contains_safety_rules():
    assert "SAFETY RULES" in SYSTEM_PROMPTS["en"]


def test_system_prompt_contains_ppe_requirement():
    assert "PPE" in SYSTEM_PROMPTS["en"]


def test_system_prompt_contains_biological_cultural_first_rule():
    assert "NEVER list a chemical solution before all biological" in SYSTEM_PROMPTS["en"]


# ---------------------------------------------------------------------------
# 2. validate_remedy_ordering — pure function tests (no LLM needed)
# ---------------------------------------------------------------------------


def test_validate_ordering_returns_true_when_bio_precedes_chemical():
    response = (
        "a. Biological/Cultural Solutions\n"
        "   - Use neem oil spray\n"
        "b. Chemical Solutions\n"
        "   - Mancozeb: dosage 2 g/L, PHI 7 days\n"
    )
    is_valid, positions = validate_remedy_ordering(response)
    assert is_valid is True
    assert positions["biological"] < positions["chemical"]


def test_validate_ordering_returns_false_when_chemical_precedes_bio():
    response = (
        "b. Chemical Solutions\n"
        "   - Mancozeb: dosage 2 g/L, PHI 7 days\n"
        "a. Biological/Cultural Solutions\n"
        "   - Use neem oil spray\n"
    )
    is_valid, positions = validate_remedy_ordering(response)
    assert is_valid is False
    assert positions["chemical"] < positions["biological"]


def test_validate_ordering_returns_true_when_no_chemical_section():
    response = (
        "a. Biological/Cultural Solutions\n"
        "   - Remove infected plant debris\n"
        "   - Apply crop rotation\n"
    )
    is_valid, positions = validate_remedy_ordering(response)
    assert is_valid is True
    assert positions["chemical"] is None


def test_validate_ordering_returns_true_when_no_bio_section():
    # Chemical only (e.g. in an edge-case response) — no bio to violate ordering
    response = (
        "b. Chemical Solutions\n"
        "   - Mancozeb: dosage 2 g/L, PHI 7 days\n"
    )
    is_valid, positions = validate_remedy_ordering(response)
    # Both present? No — biological is absent, so no ordering violation
    assert is_valid is True
    assert positions["biological"] is None


def test_validate_ordering_positions_are_correct_char_offsets():
    bio_text = "Biological/Cultural Solutions"
    chem_text = "Chemical Solutions"
    response = f"Intro text.\n{bio_text}\nSome detail.\n{chem_text}\nEnd."
    _, positions = validate_remedy_ordering(response)
    assert response[positions["biological"]:].startswith(bio_text)
    assert response[positions["chemical"]:].startswith(chem_text)


def test_validate_ordering_case_insensitive():
    # Lowercase markers should still be detected
    response = "biological/cultural solutions first\nchemical solutions second"
    is_valid, _ = validate_remedy_ordering(response)
    assert is_valid is True


# ---------------------------------------------------------------------------
# 3. get_ipm_response — LLM client mocked
# ---------------------------------------------------------------------------


def _build_mock_client(response_text: str):
    """Return a mock openai.OpenAI client that returns *response_text*."""
    mock_choice = MagicMock()
    mock_choice.message.content = response_text

    mock_completion = MagicMock()
    mock_completion.choices = [mock_choice]

    mock_client = MagicMock()
    mock_client.chat.completions.create.return_value = mock_completion
    return mock_client


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_returns_string(mock_config, mock_openai_cls):
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    bio_first_response = (
        "a. Biological/Cultural Solutions\n- Neem oil\n"
        "b. Chemical Solutions\n- Mancozeb: dosage 2g/L, PHI 7 days\n"
        "PPE required: hands gloves, respiratory mask, eye/face goggles, body suit"
    )
    mock_openai_cls.return_value = _build_mock_client(bio_first_response)

    result = get_ipm_response("My tomatoes have spots.", [], timeout_seconds=30)
    assert isinstance(result, str)
    assert len(result) > 0


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_passes_system_prompt(mock_config, mock_openai_cls):
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    get_ipm_response("My tomatoes have spots.", [], timeout_seconds=30)

    call_args = mock_client.chat.completions.create.call_args
    messages_sent = call_args.kwargs.get("messages") or call_args.args[0] if call_args.args else call_args.kwargs["messages"]
    # The first message must be the system prompt
    assert messages_sent[0]["role"] == "system"
    assert messages_sent[0]["content"] == get_system_prompt("en")


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_includes_conversation_history(mock_config, mock_openai_cls):
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    history = [
        {"role": "user", "content": "Hello"},
        {"role": "assistant", "content": "Hello! How can I help?"},
    ]
    get_ipm_response("My crop has spots.", history, timeout_seconds=30)

    call_args = mock_client.chat.completions.create.call_args
    messages_sent = call_args.kwargs.get("messages") or call_args.kwargs["messages"]
    roles = [m["role"] for m in messages_sent]
    # system + 2 history + new user
    assert roles == ["system", "user", "assistant", "user"]


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_raises_llm_timeout_error(mock_config, mock_openai_cls):
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = MagicMock()
    mock_client.chat.completions.create.side_effect = openai.APITimeoutError(
        request=MagicMock()
    )
    mock_openai_cls.return_value = mock_client

    with pytest.raises(LLMTimeoutError):
        get_ipm_response("Some question.", [], timeout_seconds=5)


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_raises_llm_api_error(mock_config, mock_openai_cls):
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = MagicMock()
    mock_client.chat.completions.create.side_effect = openai.APIError(
        message="Internal server error", request=MagicMock(), body=None
    )
    mock_openai_cls.return_value = mock_client

    with pytest.raises(LLMAPIError):
        get_ipm_response("Some question.", [], timeout_seconds=5)


# ---------------------------------------------------------------------------
# 4. Retry and disclaimer behaviour on ordering violation
# ---------------------------------------------------------------------------


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_retries_on_ordering_violation(mock_config, mock_openai_cls):
    """First call returns chemical before bio; second call returns correct order."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    bad_response = (
        "b. Chemical Solutions\n- Mancozeb: dosage 2g/L, PHI 7 days\n"
        "a. Biological/Cultural Solutions\n- Neem oil\n"
    )
    good_response = (
        "a. Biological/Cultural Solutions\n- Neem oil\n"
        "b. Chemical Solutions\n- Mancozeb: dosage 2g/L, PHI 7 days\n"
    )

    mock_choice_bad = MagicMock()
    mock_choice_bad.message.content = bad_response
    mock_compl_bad = MagicMock()
    mock_compl_bad.choices = [mock_choice_bad]

    mock_choice_good = MagicMock()
    mock_choice_good.message.content = good_response
    mock_compl_good = MagicMock()
    mock_compl_good.choices = [mock_choice_good]

    mock_client = MagicMock()
    mock_client.chat.completions.create.side_effect = [mock_compl_bad, mock_compl_good]
    mock_openai_cls.return_value = mock_client

    result = get_ipm_response("My crops have spots.", [], session_id="sess-001")
    # Should return the good response (no disclaimer needed)
    assert _ORDERING_DISCLAIMER not in result
    assert "Biological/Cultural Solutions" in result
    # LLM was called twice
    assert mock_client.chat.completions.create.call_count == 2


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_prepends_disclaimer_when_retry_also_violates(mock_config, mock_openai_cls):
    """Both first and retry calls return chemical before bio — disclaimer expected."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    bad_response = (
        "b. Chemical Solutions\n- Mancozeb: dosage 2g/L, PHI 7 days\n"
        "a. Biological/Cultural Solutions\n- Neem oil\n"
    )

    mock_choice = MagicMock()
    mock_choice.message.content = bad_response
    mock_compl = MagicMock()
    mock_compl.choices = [mock_choice]

    mock_client = MagicMock()
    mock_client.chat.completions.create.return_value = mock_compl
    mock_openai_cls.return_value = mock_client

    result = get_ipm_response("My crops have spots.", [], session_id="sess-002")
    assert result.startswith(_ORDERING_DISCLAIMER)
    # LLM was called twice (first attempt + one retry)
    assert mock_client.chat.completions.create.call_count == 2


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_no_disclaimer_when_ordering_valid(mock_config, mock_openai_cls):
    """No ordering violation → no disclaimer prepended."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    good_response = (
        "a. Biological/Cultural Solutions\n- Neem oil\n"
        "b. Chemical Solutions\n- Mancozeb: dosage 2g/L, PHI 7 days\n"
    )
    mock_openai_cls.return_value = _build_mock_client(good_response)

    result = get_ipm_response("Spots on rice.", [], session_id="sess-003")
    assert not result.startswith(_ORDERING_DISCLAIMER)
    assert result == good_response


# ---------------------------------------------------------------------------
# 5. Separate-message RAG context injection (new clean design)
# ---------------------------------------------------------------------------


def test_get_system_prompt_resolves_out_of_scope_refusal_for_english():
    """English out_of_scope_refusal must NOT contain the literal placeholder."""
    prompt = get_system_prompt("en")
    assert "{out_of_scope_refusal}" not in prompt
    assert "I can only assist with agricultural IPM topics." in prompt


def test_get_system_prompt_resolves_out_of_scope_refusal_for_hindi():
    """Hindi prompt must contain the Hindi refusal phrase, not the placeholder."""
    prompt = get_system_prompt("hi")
    assert "{out_of_scope_refusal}" not in prompt
    assert "मैं केवल कृषि IPM विषयों में सहायता कर सकता हूँ।" in prompt


def test_get_system_prompt_unknown_code_falls_back_to_english():
    """Unknown language code must return the English prompt (placeholder resolved)."""
    prompt = get_system_prompt("xx-UNKNOWN")
    assert "{out_of_scope_refusal}" not in prompt
    assert "I can only assist with agricultural IPM topics." in prompt


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_context_is_separate_system_message(mock_config, mock_openai_cls):
    """When retrieved_context is non-empty, it must appear as a second system message
    at index 1, NOT spliced into the first system message at index 0."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    context = "[Source: Soybean — Disease / Pest]\nBacterial blight causes water-soaked lesions."
    get_ipm_response(
        "My soybean leaves have spots.",
        [],
        timeout_seconds=5,
        retrieved_context=context,
    )

    call_args = mock_client.chat.completions.create.call_args
    messages_sent = call_args.kwargs.get("messages") or call_args.args[0]

    # First message: static system prompt only — context must NOT be in it
    assert messages_sent[0]["role"] == "system"
    assert "Bacterial blight" not in messages_sent[0]["content"], (
        "RAG context must NOT be spliced into the static system prompt"
    )

    # Second message: the KB grounding block
    assert messages_sent[1]["role"] == "system"
    assert context.strip() in messages_sent[1]["content"], (
        "RAG context must appear verbatim in the second system message"
    )
    assert "Factual Context" in messages_sent[1]["content"]


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_no_context_sends_single_system_message(mock_config, mock_openai_cls):
    """When retrieved_context is empty, only one system message must be sent."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    get_ipm_response("My crop has spots.", [], timeout_seconds=5, retrieved_context="")

    call_args = mock_client.chat.completions.create.call_args
    messages_sent = call_args.kwargs.get("messages") or call_args.args[0]

    system_messages = [m for m in messages_sent if m["role"] == "system"]
    assert len(system_messages) == 1, (
        f"Empty context should produce exactly 1 system message, got {len(system_messages)}"
    )


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_whitespace_context_sends_single_system_message(mock_config, mock_openai_cls):
    """Whitespace-only context must not add a second system message."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    get_ipm_response("My crop has spots.", [], timeout_seconds=5, retrieved_context="   \n  ")

    call_args = mock_client.chat.completions.create.call_args
    messages_sent = call_args.kwargs.get("messages") or call_args.args[0]

    system_messages = [m for m in messages_sent if m["role"] == "system"]
    assert len(system_messages) == 1


# ---------------------------------------------------------------------------
# 6. Weather context injection as a separate system message
# ---------------------------------------------------------------------------


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_weather_success_adds_system_message(mock_config, mock_openai_cls):
    """Successful weather dict must add a third system message after RAG context."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    get_ipm_response(
        "My soybean has spots.", [],
        timeout_seconds=5,
        retrieved_context="[Source: Soybean]\nSome facts.",
        weather_context={"temperature": 28.5, "windspeed": 12.0,
                         "condition": "Partly Cloudy", "status": "success"},
        region_name="Nagpur",
    )
    msgs = mock_client.chat.completions.create.call_args.kwargs.get("messages") or \
           mock_client.chat.completions.create.call_args.args[0]
    sys_msgs = [m for m in msgs if m["role"] == "system"]
    assert len(sys_msgs) == 3, f"Expected 3 system messages, got {len(sys_msgs)}"
    w = sys_msgs[2]["content"]
    assert "Nagpur" in w and "28.5" in w and "12.0" in w and "Partly Cloudy" in w


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_weather_failed_no_extra_message(mock_config, mock_openai_cls):
    """Failed weather fetch must NOT add a weather system message."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    get_ipm_response(
        "My soybean has spots.", [], timeout_seconds=5,
        weather_context={"temperature": "Unknown", "windspeed": "Unknown",
                         "condition": "Unknown", "status": "failed"},
        region_name="Nagpur",
    )
    msgs = mock_client.chat.completions.create.call_args.kwargs.get("messages") or \
           mock_client.chat.completions.create.call_args.args[0]
    assert sum(1 for m in msgs if m["role"] == "system") == 1


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_weather_none_no_extra_message(mock_config, mock_openai_cls):
    """None weather_context must produce exactly 1 system message."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    get_ipm_response("My soybean has spots.", [], timeout_seconds=5, weather_context=None)
    msgs = mock_client.chat.completions.create.call_args.kwargs.get("messages") or \
           mock_client.chat.completions.create.call_args.args[0]
    assert sum(1 for m in msgs if m["role"] == "system") == 1


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_spray_adverse_weather_includes_advisory(mock_config, mock_openai_cls):
    """Adverse conditions must include SPRAY DELAY ADVISORY in the weather message."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    get_ipm_response(
        "Can I spray today?", [], timeout_seconds=5,
        weather_context={"temperature": 22.0, "windspeed": 18.0,
                         "condition": "Moderate Rain", "status": "success"},
        region_name="Salem",
    )
    msgs = mock_client.chat.completions.create.call_args.kwargs.get("messages") or \
           mock_client.chat.completions.create.call_args.args[0]
    sys_msgs = [m for m in msgs if m["role"] == "system"]
    weather_content = sys_msgs[-1]["content"]
    assert "SPRAY DELAY ADVISORY" in weather_content
    assert "Moderate Rain" in weather_content


@patch("ipm_engine.openai.OpenAI")
@patch("ipm_engine.config")
def test_get_ipm_response_message_order_prompt_rag_weather_history_user(mock_config, mock_openai_cls):
    """Array order must be: sys_prompt, rag_context, weather, hist_user, hist_asst, new_user."""
    mock_config.LLM_API_KEY = "test-api-key"
    mock_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
    mock_config.LLM_MODEL_NAME = "gpt-4o-mini"
    mock_client = _build_mock_client("Biological/Cultural Solutions\nChemical Solutions")
    mock_openai_cls.return_value = mock_client

    get_ipm_response(
        "My crop has spots.",
        [{"role": "user", "content": "Prev Q"}, {"role": "assistant", "content": "Prev A"}],
        timeout_seconds=5,
        retrieved_context="KB facts here.",
        weather_context={"temperature": 25.0, "windspeed": 8.0,
                         "condition": "Clear Sky", "status": "success"},
        region_name="Jaipur",
    )
    msgs = mock_client.chat.completions.create.call_args.kwargs.get("messages") or \
           mock_client.chat.completions.create.call_args.args[0]
    roles = [m["role"] for m in msgs]
    assert roles == ["system", "system", "system", "user", "assistant", "user"], \
        f"Expected [sys×3, user, asst, user], got {roles}"
    assert "KB facts here." not in msgs[0]["content"]
    assert "Jaipur" not in msgs[0]["content"]
    assert "KB facts here." in msgs[1]["content"]
    assert "Jaipur" in msgs[2]["content"]
