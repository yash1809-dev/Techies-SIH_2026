"""Hybrid RAG retrieval module for the agri-ipm-chatbot.

Provides a single public function:

    retrieve(query: str, top_k: int = 3) -> list[dict]

Each returned dict has keys: chunk_id, crop, section, text, score.

The hybrid score is:
    score = alpha * normalised_bm25_score + (1 - alpha) * cosine_similarity

with alpha = 0.4 by default (tunable via RAG_BM25_ALPHA env var).

Indexes are loaded lazily on the first call to retrieve() and then cached
for the lifetime of the process.  All processing is fully offline.
"""

from __future__ import annotations

import json
import logging
import os
import pickle
import re
from functools import lru_cache
from pathlib import Path
from typing import Any

import numpy as np

logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Index paths (mirrors ingest.py — single source of truth via shared constant)
# ---------------------------------------------------------------------------
_HERE = Path(__file__).parent
_INDEX_DIR = _HERE / "data" / "indexes"
_CHUNKS_PATH = _INDEX_DIR / "chunks.json"
_BM25_PATH = _INDEX_DIR / "bm25.pkl"
_EMBEDDINGS_PATH = _INDEX_DIR / "embeddings.npy"
_EMBEDDING_META_PATH = _INDEX_DIR / "embedding_meta.json"

# Hybrid mixing weight: fraction of the score that comes from BM25.
# Override with RAG_BM25_ALPHA environment variable (float in [0, 1]).
_DEFAULT_ALPHA: float = 0.4


def _get_alpha() -> float:
    raw = os.environ.get("RAG_BM25_ALPHA", "").strip()
    if raw:
        try:
            val = float(raw)
            if 0.0 <= val <= 1.0:
                return val
            logger.warning(
                "RAG_BM25_ALPHA='%s' is outside [0, 1]; using default %.1f.",
                raw, _DEFAULT_ALPHA,
            )
        except ValueError:
            logger.warning(
                "RAG_BM25_ALPHA='%s' is not a valid float; using default %.1f.",
                raw, _DEFAULT_ALPHA,
            )
    return _DEFAULT_ALPHA


# ---------------------------------------------------------------------------
# Lazy index loading
# ---------------------------------------------------------------------------

class _IndexBundle:
    """Holds all loaded index artefacts."""
    __slots__ = ("chunks", "bm25", "embeddings", "meta")

    def __init__(
        self,
        chunks: list[dict],
        bm25: Any,
        embeddings: np.ndarray,
        meta: list[dict],
    ) -> None:
        self.chunks = chunks          # list of {chunk_id, crop, section, text}
        self.bm25 = bm25              # BM25Okapi instance
        self.embeddings = embeddings  # float32 (N, D), unit-norm
        self.meta = meta              # [{chunk_id, crop, section}, …]


_index_bundle: _IndexBundle | None = None


def _load_indexes() -> _IndexBundle:
    """Load all four index files from disk. Raises RuntimeError if missing."""
    for path in (_CHUNKS_PATH, _BM25_PATH, _EMBEDDINGS_PATH, _EMBEDDING_META_PATH):
        if not path.is_file():
            raise RuntimeError(
                f"RAG index file not found: {path}\n"
                "Run `python ingest.py` from the agri_ipm_chatbot/ directory to build indexes."
            )

    with open(_CHUNKS_PATH, encoding="utf-8") as fh:
        chunks: list[dict] = json.load(fh)

    with open(_BM25_PATH, "rb") as fh:
        bm25 = pickle.load(fh)  # noqa: S301 — trusted local file

    embeddings: np.ndarray = np.load(str(_EMBEDDINGS_PATH))

    with open(_EMBEDDING_META_PATH, encoding="utf-8") as fh:
        meta: list[dict] = json.load(fh)

    logger.info(
        "RAG indexes loaded: %d chunks, embeddings shape %s.",
        len(chunks), embeddings.shape,
    )
    return _IndexBundle(chunks, bm25, embeddings, meta)


def _ensure_indexes() -> _IndexBundle:
    """Return the cached bundle, loading from disk on first call."""
    global _index_bundle
    if _index_bundle is None:
        _index_bundle = _load_indexes()
    return _index_bundle


# ---------------------------------------------------------------------------
# Tokenisation (must match ingest.py exactly)
# ---------------------------------------------------------------------------

def _tokenise(text: str) -> list[str]:
    text = text.lower()
    text = re.sub(r"[^a-z0-9\s]", " ", text)
    return text.split()


# ---------------------------------------------------------------------------
# Embedding helper (lazy model load)
# ---------------------------------------------------------------------------

_embed_model = None


def _get_embed_model():
    global _embed_model
    if _embed_model is None:
        from sentence_transformers import SentenceTransformer
        logger.info("Loading sentence-transformer model for query encoding …")
        _embed_model = SentenceTransformer("sentence-transformers/all-MiniLM-L6-v2")
    return _embed_model


def _embed_query(query: str) -> np.ndarray:
    """Return a unit-norm float32 vector for *query*."""
    model = _get_embed_model()
    vec = model.encode(query, convert_to_numpy=True, normalize_embeddings=True)
    return vec.astype(np.float32)


# ---------------------------------------------------------------------------
# Retrieval
# ---------------------------------------------------------------------------

def retrieve(query: str, top_k: int = 3) -> list[dict]:
    """Return the top-k most relevant chunks for *query*.

    Parameters
    ----------
    query:
        The farmer's question or the English translation of it.
    top_k:
        Number of chunks to return. Defaults to 3.

    Returns
    -------
    list[dict]
        Each dict: {chunk_id, crop, section, text, score}
        Sorted by descending hybrid score.

    Raises
    ------
    RuntimeError
        If the indexes have not been built yet (ingest.py not run).
    """
    if not query or not query.strip():
        return []

    bundle = _ensure_indexes()
    alpha = _get_alpha()
    n = len(bundle.chunks)

    # --- BM25 sparse scores ---
    bm25_raw: np.ndarray = np.array(
        bundle.bm25.get_scores(_tokenise(query)), dtype=np.float64
    )
    bm25_max = bm25_raw.max()
    bm25_norm: np.ndarray = (bm25_raw / bm25_max) if bm25_max > 0 else bm25_raw

    # --- Dense cosine similarity ---
    query_vec = _embed_query(query)  # shape (D,)
    # embeddings are unit-norm → dot product == cosine similarity
    cosine_sim: np.ndarray = (bundle.embeddings @ query_vec).astype(np.float64)
    # Shift from [-1, 1] to [0, 1]
    cosine_norm = (cosine_sim + 1.0) / 2.0

    # --- Hybrid score ---
    hybrid: np.ndarray = alpha * bm25_norm + (1.0 - alpha) * cosine_norm

    # --- Top-k selection ---
    top_k = min(top_k, n)
    top_indices = np.argpartition(hybrid, -top_k)[-top_k:]
    top_indices = top_indices[np.argsort(hybrid[top_indices])[::-1]]

    results: list[dict] = []
    for idx in top_indices:
        chunk = bundle.chunks[idx]
        results.append(
            {
                "chunk_id": chunk["chunk_id"],
                "crop": chunk["crop"],
                "section": chunk["section"],
                "text": chunk["text"],
                "score": float(hybrid[idx]),
            }
        )

    logger.debug(
        "retrieve(query=%r, top_k=%d) → %s",
        query[:60],
        top_k,
        [(r["chunk_id"], round(r["score"], 3)) for r in results],
    )
    return results
