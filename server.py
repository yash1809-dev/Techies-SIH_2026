"""Production FastAPI server — agri-ipm-chatbot REST API.

Exposes the complete 11-step conversational pipeline as a single POST
endpoint so external clients (Flutter mobile app, Postman, curl, etc.)
can consume the chatbot without running Streamlit.

Run with:
    uvicorn server:app --host 0.0.0.0 --port 8000 --reload

Environment
-----------
Requires the same .env file as app.py (loaded via config.py at import time).
All existing modules (ipm_engine, rag, weather, translation, logger, db)
are imported from the same directory — no path manipulation needed when the
server is launched from agri_ipm_chatbot/.
"""

from __future__ import annotations

import logging
import re
import uuid
from typing import Any

# ---------------------------------------------------------------------------
# FastAPI and middleware imports
# ---------------------------------------------------------------------------
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

# ---------------------------------------------------------------------------
# Core pipeline imports — config first so fail-fast runs before anything else
# ---------------------------------------------------------------------------
import config  # noqa: F401 — side-effect: loads .env and validates required vars
import db
import ipm_engine
import logger
import rag
import translation
import weather

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s — %(message)s",
    datefmt="%Y-%m-%dT%H:%M:%S",
)
_log = logging.getLogger("agri_ipm_server")

# ---------------------------------------------------------------------------
# Region → GPS coordinate map (mirrors app.py)
# Each value: (latitude, longitude, English_display_name)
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

# ---------------------------------------------------------------------------
# In-memory session store
# Keyed by session_id (str).  Each entry holds the mutable state that
# app.py stores in st.session_state for a conversation.
# ---------------------------------------------------------------------------
# Structure of each entry:
#   {
#     "llm_history": list[dict],        # OpenAI-format prior turns
#     "last_recommended_remedy": str | None,
#     "last_recommended_crop":   str | None,
#     "language_code":           str,   # cached from last request
#   }
_SESSIONS: dict[str, dict[str, Any]] = {}


def _get_or_create_session(session_id: str, language_code: str) -> dict[str, Any]:
    """Return the session dict for *session_id*, creating it on first access."""
    if session_id not in _SESSIONS:
        _SESSIONS[session_id] = {
            "llm_history": [],
            "last_recommended_remedy": None,
            "last_recommended_crop": None,
            "language_code": language_code,
            "session_id": session_id,
            "session_language_code": language_code,
        }
    else:
        # Update the language code in case the user switched mid-session.
        _SESSIONS[session_id]["language_code"] = language_code
        _SESSIONS[session_id]["session_language_code"] = language_code
    return _SESSIONS[session_id]


# ---------------------------------------------------------------------------
# FastAPI app
# ---------------------------------------------------------------------------
app = FastAPI(
    title="Agricultural IPM Chatbot API",
    description=(
        "REST API exposing the full IPM advisory pipeline: "
        "RAG retrieval, live weather grounding, and LLM-powered diagnosis."
    ),
    version="1.0.0",
)

# CORS — allow all origins so the Flutter mobile client can connect regardless
# of which network interface it reaches the server from.
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


# ---------------------------------------------------------------------------
# Pydantic request / response models
# ---------------------------------------------------------------------------
class ChatRequest(BaseModel):
    """Validated incoming payload for POST /api/chat."""

    user_input: str = Field(
        ...,
        min_length=1,
        max_length=2000,
        description="The farmer's message in any supported language.",
    )
    language_code: str = Field(
        ...,
        min_length=2,
        max_length=10,
        description="BCP-47 language code, e.g. 'hi', 'ta', 'en'.",
    )
    region_name: str = Field(
        ...,
        min_length=1,
        description="Agricultural hub name matching a REGION_COORDS key (case-insensitive).",
    )
    session_id: str = Field(
        ...,
        min_length=1,
        description="Client-supplied UUID that identifies the conversation session.",
    )


class ChatResponse(BaseModel):
    """Successful response envelope."""

    status: str = "success"
    response: str
    session_id: str
    weather: dict | None = None
    rag_chunks_used: int = 0


class ErrorResponse(BaseModel):
    """Error response envelope — always returned as JSON, never a raw 500."""

    status: str = "error"
    detail: str


# ---------------------------------------------------------------------------
# Health-check endpoint
# ---------------------------------------------------------------------------
@app.get("/health", tags=["meta"])
def health() -> dict:
    """Simple liveness probe — returns 200 immediately."""
    return {"status": "ok", "service": "agri-ipm-chatbot"}


# ---------------------------------------------------------------------------
# Supported regions endpoint
# ---------------------------------------------------------------------------
@app.get("/api/regions", tags=["meta"])
def list_regions() -> dict:
    """Return the list of supported region slugs and their display names."""
    return {
        "regions": [
            {"slug": slug, "display_name": coords[2], "lat": coords[0], "lon": coords[1]}
            for slug, coords in REGION_COORDS.items()
        ]
    }


# ---------------------------------------------------------------------------
# Main chat endpoint
# ---------------------------------------------------------------------------
@app.post(
    "/api/chat",
    response_model=ChatResponse,
    responses={
        400: {"model": ErrorResponse, "description": "Invalid request (bad region, bad language)"},
        503: {"model": ErrorResponse, "description": "LLM or translation service timeout"},
        500: {"model": ErrorResponse, "description": "Unexpected internal error"},
    },
    tags=["chat"],
)
def chat(req: ChatRequest) -> ChatResponse:
    """
    Full 11-step IPM pipeline:

    1.  Validate and normalise user input.
    2.  Validate language_code against SUPPORTED_LANGUAGE_CODES.
    3.  Resolve region_name → GPS coordinates.
    4.  Retrieve or create in-memory session state.
    5.  Translate user input → English.
    6.  Hybrid RAG retrieval (BM25 + sentence-transformer, top-3 chunks).
    7.  Live weather fetch for selected region.
    8.  Call ipm_engine.get_ipm_response() with full context.
    9.  Confirmation detection + SQLite logging.
    10. Translate English response → farmer language.
    11. Update in-memory session state; return clean JSON response.
    """
    # ------------------------------------------------------------------
    # Step 1 — Normalise and basic validation
    # ------------------------------------------------------------------
    user_input = req.user_input.strip()
    if not user_input:
        raise HTTPException(status_code=400, detail="user_input must not be blank.")

    language_code = req.language_code.strip().lower()
    # Konkani uses three-letter code — preserve capitalisation quirks.
    # Normalise: "kok" stays "kok", "HI" → "hi", etc.
    # The SUPPORTED_LANGUAGE_CODES frozenset stores everything lowercase except "kok".
    # Do a case-insensitive lookup.
    matched_lang = next(
        (code for code in translation.SUPPORTED_LANGUAGE_CODES
         if code.lower() == language_code),
        None,
    )
    if matched_lang is None:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Unsupported language_code '{req.language_code}'. "
                f"Supported codes: {sorted(translation.SUPPORTED_LANGUAGE_CODES)}"
            ),
        )
    language_code = matched_lang

    # ------------------------------------------------------------------
    # Step 2 — Resolve region
    # ------------------------------------------------------------------
    region_slug = req.region_name.strip().lower()
    if region_slug not in REGION_COORDS:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Unknown region_name '{req.region_name}'. "
                f"Supported regions: {sorted(REGION_COORDS.keys())}"
            ),
        )
    lat, lon, region_display = REGION_COORDS[region_slug]

    # ------------------------------------------------------------------
    # Step 3 — Session state
    # ------------------------------------------------------------------
    session_id = req.session_id.strip() or str(uuid.uuid4())
    session = _get_or_create_session(session_id, language_code)

    _log.info(
        "chat request  session=%s  lang=%s  region=%s  input_len=%d",
        session_id, language_code, region_display, len(user_input),
    )

    # ------------------------------------------------------------------
    # Step 4 — Translate to English
    # ------------------------------------------------------------------
    try:
        english_input: str = translation.translate_to_english(user_input, language_code)
    except translation.TranslationTimeoutError as exc:
        _log.warning("Translation timeout  session=%s  error=%s", session_id, exc)
        raise HTTPException(
            status_code=503,
            detail="Translation service timed out. Please retry.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        _log.error("Translation error  session=%s  error=%s", session_id, exc)
        # Degrade gracefully — proceed with untranslated input.
        english_input = user_input

    # ------------------------------------------------------------------
    # Step 5 — Hybrid RAG retrieval (graceful degradation on failure)
    # ------------------------------------------------------------------
    rag_context: str = ""
    rag_chunks_used: int = 0
    try:
        chunks = rag.retrieve(english_input, top_k=3)
        if chunks:
            rag_chunks_used = len(chunks)
            rag_context = "\n\n".join(
                f"[Source: {c['crop']} — {c['section']}]\n{c['text']}"
                for c in chunks
            )
            for chunk in chunks:
                _log.debug(
                    "RAG hit  score=%.4f  crop=%s  section=%s",
                    chunk["score"], chunk["crop"], chunk["section"],
                )
    except RuntimeError:
        _log.warning(
            "RAG indexes not built — degrading to no-context mode.  session=%s",
            session_id,
        )
    except Exception as exc:  # noqa: BLE001
        _log.warning("RAG retrieval failed  session=%s  error=%s", session_id, exc)

    # ------------------------------------------------------------------
    # Step 6 — Live weather fetch (always attempted; failure is silent)
    # ------------------------------------------------------------------
    raw_weather: dict = weather.get_live_weather(lat, lon)
    _log.info(
        "weather  region=%s  status=%s  temp=%s  condition=%s",
        region_display,
        raw_weather.get("status"),
        raw_weather.get("temperature"),
        raw_weather.get("condition"),
    )

    # ------------------------------------------------------------------
    # Step 7 — IPM engine
    # ------------------------------------------------------------------
    try:
        english_response: str = ipm_engine.get_ipm_response(
            user_message_english=english_input,
            conversation_history=session["llm_history"],
            session_id=session_id,
            language_code=language_code,
            retrieved_context=rag_context,
            weather_context=raw_weather,
            region_name=region_display,
        )
    except ipm_engine.LLMTimeoutError as exc:
        _log.warning("LLM timeout  session=%s  error=%s", session_id, exc)
        raise HTTPException(
            status_code=503,
            detail="The advisor is currently unavailable. Please try again.",
        ) from exc
    except ipm_engine.LLMAPIError as exc:
        _log.error("LLM API error  session=%s  error=%s", session_id, exc)
        raise HTTPException(
            status_code=503,
            detail="LLM service returned an error. Please retry.",
        ) from exc
    except Exception as exc:  # noqa: BLE001
        _log.exception("Unexpected IPM engine error  session=%s", session_id)
        raise HTTPException(
            status_code=500,
            detail="An unexpected error occurred while generating the advisory.",
        ) from exc

    # ------------------------------------------------------------------
    # Step 8 — Confirmation detection + SQLite logging (swallow all errors)
    # ------------------------------------------------------------------
    try:
        if logger.is_confirmation(english_input, session):
            record = logger.build_confirmation_record(session, english_input)
            db_accessor = db.DatabaseAccessor(config.DB_PATH)
            db_accessor.ensure_schema()
            logger.log_confirmation(record, db_accessor)
            _log.info(
                "Confirmation logged  session=%s  remedy=%s",
                session_id, session.get("last_recommended_remedy"),
            )
    except Exception as exc:  # noqa: BLE001
        _log.warning(
            "Confirmation logging failed (non-fatal)  session=%s  error=%s",
            session_id, exc,
        )

    # ------------------------------------------------------------------
    # Step 9 — Extract remedy + crop from English response (update session)
    # ------------------------------------------------------------------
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
        session["last_recommended_remedy"] = remedy_match.group(1).strip()

    crop_match = re.search(
        r"(?:Diagnosis:.*?(?:in|on|for)\s+)([a-zA-Z ]+)",
        english_response,
        re.IGNORECASE,
    )
    if crop_match:
        session["last_recommended_crop"] = crop_match.group(1).strip()

    # ------------------------------------------------------------------
    # Step 10 — Update LLM conversation history
    # ------------------------------------------------------------------
    session["llm_history"].append({"role": "user",      "content": english_input})
    session["llm_history"].append({"role": "assistant", "content": english_response})

    # ------------------------------------------------------------------
    # Step 11 — Translate response back to farmer language
    # ------------------------------------------------------------------
    try:
        native_response: str = translation.translate_from_english(
            english_response, language_code
        )
    except translation.TranslationTimeoutError as exc:
        _log.warning(
            "Response translation timeout  session=%s  error=%s", session_id, exc
        )
        # Degrade gracefully — return English response rather than failing.
        native_response = english_response
    except Exception as exc:  # noqa: BLE001
        _log.error(
            "Response translation error  session=%s  error=%s", session_id, exc
        )
        native_response = english_response

    _log.info(
        "chat response  session=%s  response_len=%d  rag_chunks=%d",
        session_id, len(native_response), rag_chunks_used,
    )

    return ChatResponse(
        status="success",
        response=native_response,
        session_id=session_id,
        weather=raw_weather if raw_weather.get("status") == "success" else None,
        rag_chunks_used=rag_chunks_used,
    )
