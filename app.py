"""Streamlit chat UI entry point for the agri-ipm-chatbot.

Importing config first triggers fail-fast validation of all required
environment variables before any Streamlit UI is rendered (Req 7.1-7.5).
"""

import config  # noqa: F401 — side-effect import; populates constants + validates env

import re
import uuid

import streamlit as st

import db
import ipm_engine
import logger
import rag
import weather
import translation


# ---------------------------------------------------------------------------
# Agricultural hub regions — GPS coordinates for live weather lookup.
# Each value is (lat, lon, English_display_name).
# ---------------------------------------------------------------------------
REGION_COORDS: dict[str, tuple[float, float, str]] = {
    "dehradun":      (30.3165,  78.0322, "Dehradun"),
    "nagpur":        (21.1458,  79.0882, "Nagpur"),
    "amritsar":      (31.6340,  74.8723, "Amritsar"),
    "salem":         (11.6643,  78.1460, "Salem"),
    "mysuru":        (12.2958,  76.6394, "Mysuru"),
    "bhopal":        (23.2599,  77.4126, "Bhopal"),
    "visakhapatnam": (17.6868,  83.2185, "Visakhapatnam"),
    "patna":         (25.5941,  85.1376, "Patna"),
    "kochi":         ( 9.9312,  76.2673, "Kochi"),
    "jaipur":        (26.9124,  75.7873, "Jaipur"),
}


def main() -> None:
    # ------------------------------------------------------------------
    # Session state initialisation
    # Only sets keys that don't already exist so Streamlit re-runs don't
    # reset in-progress conversation state.
    # ------------------------------------------------------------------
    if "chat_history" not in st.session_state:
        st.session_state.chat_history = []

    if "session_language_code" not in st.session_state:
        st.session_state.session_language_code = "en"

    if "session_id" not in st.session_state:
        st.session_state.session_id = str(uuid.uuid4())

    if "last_recommended_remedy" not in st.session_state:
        st.session_state.last_recommended_remedy = None

    if "last_recommended_crop" not in st.session_state:
        st.session_state.last_recommended_crop = None

    if "llm_history" not in st.session_state:
        st.session_state.llm_history = []

    if "rag_available" not in st.session_state:
        st.session_state.rag_available = True   # assume available until first failure

    if "selected_region" not in st.session_state:
        st.session_state.selected_region = "nagpur"

    # ------------------------------------------------------------------
    # Sidebar language selector (Req 1.1, 1.3, 1.5, 6.7)
    # English is pinned first; remaining codes sorted alphabetically by
    # BCP-47 code string.
    # ------------------------------------------------------------------
    _ordered_codes = ["en"] + sorted(translation.SUPPORTED_LANGUAGE_CODES - {"en"})
    current_lang = translation.get_session_language(st.session_state)
    selected_lang = st.sidebar.selectbox(
        label=translation.get_ui_label(current_lang, "sidebar_label"),
        options=_ordered_codes,
        format_func=lambda code: translation.LOCALIZATION[code]["sidebar_label"],
        index=_ordered_codes.index(current_lang),
    )
    st.session_state["session_language_code"] = selected_lang

    # ------------------------------------------------------------------
    # Sidebar region selector — drives live weather fetch on every turn
    # ------------------------------------------------------------------
    _region_keys = list(REGION_COORDS.keys())
    selected_region = st.sidebar.selectbox(
        label=translation.get_ui_label(selected_lang, "region_selector_label"),
        options=_region_keys,
        format_func=lambda key: REGION_COORDS[key][2],
        index=_region_keys.index(st.session_state.selected_region),
        key="region_selector",
    )
    st.session_state.selected_region = selected_region

    lang_code: str = translation.get_session_language(st.session_state)

    # ------------------------------------------------------------------
    # Page title (Req 8.1)
    # ------------------------------------------------------------------
    st.title(translation.get_ui_label(lang_code, "page_title"))

    # ------------------------------------------------------------------
    # Render full conversation history (Req 8.2)
    # Each message is visually labelled as "Farmer" or "IPM_Engine".
    # If any message is missing the role key the entire history is hidden
    # rather than displaying unlabelled messages (Req 8.3).
    # ------------------------------------------------------------------
    try:
        for message in st.session_state.chat_history:
            role: str = message["role"]
            display_content: str = message["display_content"]
            with st.chat_message(role):
                st.markdown(display_content)
    except (KeyError, TypeError):
        # Req 8.3: hide entire conversation history if labelling fails
        st.warning(translation.get_ui_label(lang_code, "error_history_display"))

    # ------------------------------------------------------------------
    # Chat input (Req 8.6 / task-req 8.4)
    # max_chars enforces the 1000-character per-message limit.
    # ------------------------------------------------------------------
    user_input = st.chat_input(translation.get_ui_label(lang_code, "input_placeholder"), max_chars=1000)

    # ------------------------------------------------------------------
    # Message processing pipeline (Req 1.2–1.7, 2.1–2.8, 5.1–5.6, 8.2–8.8)
    # ------------------------------------------------------------------

    # Step 1: Guard — ignore falsy / blank input (Streamlit re-run with no input)
    if not user_input or not user_input.strip():
        return

    # Step 2: Trim whitespace
    user_input = user_input.strip()

    # Step 3: Spinner wraps all processing (Req 8.4)
    with st.spinner(translation.get_ui_label(lang_code, "spinner_text")):

        # Step 4: Translate farmer input to English (Req 1.5)
        try:
            english_input: str = translation.translate_to_english(user_input, lang_code)
        except translation.TranslationTimeoutError:
            st.error(translation.get_ui_label(lang_code, "error_translation_timeout"))
            return

        # Step 4b: Hybrid RAG retrieval — fetch expert KB context (offline)
        rag_context: str = ""
        if st.session_state.rag_available:
            try:
                chunks = rag.retrieve(english_input, top_k=3)
                # Explicitly expose confidence logs into the Windows terminal console
                for chunk in chunks:
                    print(f"📊 RAG Hit Confidence Score: {chunk['score']:.4f} for Crop: {chunk['crop']}")
                if chunks:
                    rag_context = "\n\n".join(
                        f"[Source: {c['crop']} — {c['section']}]\n{c['text']}"
                        for c in chunks
                    )
            except RuntimeError:
                # Indexes not yet built — degrade gracefully, log once
                st.session_state.rag_available = False
            except Exception:  # noqa: BLE001 — never block the pipeline
                pass

        # Step 4c: Live weather fetch for the selected field region
        _lat, _lon, _region_name = REGION_COORDS[st.session_state.selected_region]
        _raw_weather: dict = weather.get_live_weather(_lat, _lon)

        # Step 5: Get IPM response from LLM (Req 2.1–2.9, 8.8)
        try:
            english_response: str = ipm_engine.get_ipm_response(
                english_input,
                st.session_state.llm_history,
                session_id=st.session_state.session_id,
                language_code=lang_code,
                retrieved_context=rag_context,
                weather_context=_raw_weather,
                region_name=_region_name,
            )
        except ipm_engine.LLMTimeoutError:
            st.error(translation.get_ui_label(lang_code, "error_llm_timeout"))
            return

        # Step 6: Confirmation logging — swallow all errors (Req 5.1–5.6)
        if logger.is_confirmation(english_input, st.session_state):
            record = logger.build_confirmation_record(st.session_state, english_input)
            try:
                db_accessor = db.DatabaseAccessor(config.DB_PATH)
                db_accessor.ensure_schema()
                logger.log_confirmation(record, db_accessor)
            except Exception:  # noqa: BLE001 — session must not be interrupted
                pass

        # Step 7: Translate IPM response back to farmer language (Req 1.6)
        try:
            native_response: str = translation.translate_from_english(
                english_response, lang_code
            )
        except translation.TranslationTimeoutError:
            st.error(translation.get_ui_label(lang_code, "error_translation_timeout"))
            return

        # Step 8: Update session state with extracted remedy and crop (Req 5.1–5.2)
        # Extract remedy: first chemical or biological recommendation line
        remedy_match = re.search(
            r"(?:Chemical Solutions?.*?[-•]\s*)([^\n:]+)",
            english_response,
            re.DOTALL | re.IGNORECASE,
        ) or re.search(
            r"(?:Biological.*?[-•]\s*)([^\n:]+)",
            english_response,
            re.DOTALL | re.IGNORECASE,
        )
        if remedy_match:
            st.session_state["last_recommended_remedy"] = remedy_match.group(1).strip()

        # Extract crop: name after "in/on/for" in a Diagnosis line
        crop_match = re.search(
            r"(?:Diagnosis:.*?(?:in|on|for)\s+)([a-zA-Z ]+)",
            english_response,
            re.IGNORECASE,
        )
        if crop_match:
            st.session_state["last_recommended_crop"] = crop_match.group(1).strip()

        # Step 9: Append to both histories (Req 8.2)
        # All appends happen atomically after the full pipeline succeeds so
        # that error paths always preserve history unchanged.
        st.session_state.chat_history.append({
            "role": "farmer",
            "content": english_input,
            "display_content": user_input,
            "language_code": lang_code,
        })
        st.session_state.chat_history.append({
            "role": "ipm_engine",
            "content": english_response,
            "display_content": native_response,
            "language_code": lang_code,
        })

        st.session_state.llm_history.append({"role": "user", "content": english_input})
        st.session_state.llm_history.append(
            {"role": "assistant", "content": english_response}
        )

    # Step 10: Render new messages outside the spinner (Req 8.2, 8.5, 8.7)
    with st.chat_message("farmer"):
        st.markdown(user_input)
    with st.chat_message("ipm_engine"):
        st.markdown(native_response)


main()
