#!/usr/bin/env python3
"""Hybrid RAG ingestion pipeline for the agri-ipm-chatbot.

Reads `data/crop_knowledge_base.md`, splits it into semantic chunks
(one chunk per crop × section combination), builds a BM25 sparse index
and a dense vector index using a local sentence-transformer model, and
saves both to `data/indexes/`.

Usage
-----
    cd agri_ipm_chatbot
    python ingest.py

All processing is fully offline once the sentence-transformer model has
been downloaded on the first run.  The model is cached by
sentence-transformers in the default HuggingFace hub cache directory
(~/.cache/huggingface/hub by default) and is NOT downloaded again on
subsequent runs.

Output files
------------
    data/indexes/chunks.json          — list of chunk dicts (id, crop, section, text)
    data/indexes/bm25.pkl             — serialised BM25Okapi object
    data/indexes/embeddings.npy       — float32 array, shape (N, 384)
    data/indexes/embedding_meta.json  — list of {chunk_id, crop, section} in row order
"""

from __future__ import annotations

import json
import logging
import os
import pickle
import re
import sys
import time
from pathlib import Path
from typing import NamedTuple

import numpy as np
from rank_bm25 import BM25Okapi
from sentence_transformers import SentenceTransformer

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    datefmt="%H:%M:%S",
)
logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
_HERE = Path(__file__).parent
KB_PATH = _HERE / "data" / "crop_knowledge_base.md"
INDEX_DIR = _HERE / "data" / "indexes"
CHUNKS_PATH = INDEX_DIR / "chunks.json"
BM25_PATH = INDEX_DIR / "bm25.pkl"
EMBEDDINGS_PATH = INDEX_DIR / "embeddings.npy"
EMBEDDING_META_PATH = INDEX_DIR / "embedding_meta.json"

# ---------------------------------------------------------------------------
# Model
# ---------------------------------------------------------------------------
# all-MiniLM-L6-v2:  22 MB, 384-dim, Apache-2.0 licence, runs fully offline
# after the first download.
EMBEDDING_MODEL_NAME = "sentence-transformers/all-MiniLM-L6-v2"


# ---------------------------------------------------------------------------
# Data structures
# ---------------------------------------------------------------------------
class Chunk(NamedTuple):
    chunk_id: str   # e.g. "soybean_crop_information"
    crop: str       # "Soybean" | "Cotton"
    section: str    # "Crop Information" | "Disease / Pest" | "Cure"
    text: str       # full section text, whitespace-normalised


# ---------------------------------------------------------------------------
# Step 1 — Parse and chunk the knowledge base
# ---------------------------------------------------------------------------

# Patterns that mark the start of a top-level crop heading
# e.g. "1. Soybean" or "2. Cotton"
_CROP_HEADING_RE = re.compile(r"^\s*\d+\.\s+(\w+)\s*$", re.MULTILINE)

# Patterns for the three sub-section headings within each crop block
# The document uses these exact strings (case-preserved)
_SECTION_HEADINGS: list[str] = [
    "Crop Information",
    "Disease / Pest",
    "Cure",
]
# Build a single regex that matches any of the three headings on its own line
_SECTION_RE = re.compile(
    r"^\s*(?:" + "|".join(re.escape(h) for h in _SECTION_HEADINGS) + r")\s*$",
    re.MULTILINE,
)


def _make_chunk_id(crop: str, section: str) -> str:
    """Convert 'Soybean' + 'Disease / Pest'  →  'soybean_disease_pest'."""
    slug = re.sub(r"[^a-z0-9]+", "_", f"{crop}_{section}".lower()).strip("_")
    return slug


def _normalise(text: str) -> str:
    """Collapse runs of blank lines to a single blank line; strip edges."""
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def parse_chunks(kb_text: str) -> list[Chunk]:
    """Split the knowledge-base markdown into one Chunk per crop × section.

    The document has the following structure (no markdown heading markers,
    plain text section labels):

        1. Soybean
        Crop Information
        <paragraphs>
        Disease / Pest
        <paragraphs>
        Cure
        <paragraphs>
        2. Cotton
        Crop Information
        ...

    Strategy
    --------
    1. Split on crop headings to get per-crop blocks.
    2. Within each crop block, split on section headings.
    3. Each resulting piece becomes one Chunk.
    """
    chunks: list[Chunk] = []

    # --- 1. Split into crop blocks ---
    crop_matches = list(_CROP_HEADING_RE.finditer(kb_text))
    if not crop_matches:
        raise ValueError(
            "No crop headings found in the knowledge base. "
            "Expected lines like '1. Soybean' or '2. Cotton'."
        )

    crop_blocks: list[tuple[str, str]] = []
    for i, match in enumerate(crop_matches):
        crop_name = match.group(1).strip()
        start = match.end()
        end = crop_matches[i + 1].start() if i + 1 < len(crop_matches) else len(kb_text)
        crop_blocks.append((crop_name, kb_text[start:end]))

    logger.info("Found %d crop block(s): %s", len(crop_blocks), [c for c, _ in crop_blocks])

    # --- 2. Within each crop block, split into sections ---
    for crop_name, block in crop_blocks:
        section_matches = list(_SECTION_RE.finditer(block))
        if not section_matches:
            logger.warning(
                "Crop block '%s' has no recognised section headings; "
                "treating entire block as a single chunk.",
                crop_name,
            )
            chunk = Chunk(
                chunk_id=_make_chunk_id(crop_name, "general"),
                crop=crop_name,
                section="General",
                text=_normalise(block),
            )
            chunks.append(chunk)
            continue

        for j, sec_match in enumerate(section_matches):
            section_name_raw = sec_match.group(0).strip()
            # Map to canonical casing
            section_name = next(
                (h for h in _SECTION_HEADINGS if h.lower() == section_name_raw.lower()),
                section_name_raw,
            )
            text_start = sec_match.end()
            text_end = (
                section_matches[j + 1].start()
                if j + 1 < len(section_matches)
                else len(block)
            )
            section_text = _normalise(block[text_start:text_end])

            if not section_text:
                logger.warning(
                    "Empty section '%s' in crop '%s'; skipping.", section_name, crop_name
                )
                continue

            chunk = Chunk(
                chunk_id=_make_chunk_id(crop_name, section_name),
                crop=crop_name,
                section=section_name,
                text=section_text,
            )
            chunks.append(chunk)
            logger.info(
                "  Chunk: id='%s'  len=%d chars", chunk.chunk_id, len(chunk.text)
            )

    if not chunks:
        raise ValueError("Parsing produced zero chunks — check the knowledge-base format.")

    logger.info("Total chunks: %d", len(chunks))
    return chunks


# ---------------------------------------------------------------------------
# Step 2 — Tokenise chunks for BM25
# ---------------------------------------------------------------------------

def _tokenise(text: str) -> list[str]:
    """Lowercase, strip punctuation, split on whitespace."""
    text = text.lower()
    text = re.sub(r"[^a-z0-9\s]", " ", text)
    return text.split()


def build_bm25_index(chunks: list[Chunk]) -> BM25Okapi:
    """Build and return a BM25Okapi index over the chunk texts."""
    logger.info("Building BM25 index …")
    tokenised = [_tokenise(c.text) for c in chunks]
    index = BM25Okapi(tokenised)
    logger.info("BM25 index built (%d documents).", len(tokenised))
    return index


# ---------------------------------------------------------------------------
# Step 3 — Generate sentence-transformer embeddings
# ---------------------------------------------------------------------------

def build_vector_index(
    chunks: list[Chunk],
    model_name: str = EMBEDDING_MODEL_NAME,
) -> tuple[np.ndarray, list[dict]]:
    """Encode all chunks; return (embeddings_array, metadata_list).

    embeddings_array — float32, shape (N, D)
    metadata_list    — [{chunk_id, crop, section}, …] in the same row order
    """
    logger.info("Loading sentence-transformer model '%s' …", model_name)
    t0 = time.perf_counter()
    model = SentenceTransformer(model_name)
    logger.info("Model loaded in %.1f s.", time.perf_counter() - t0)

    texts = [c.text for c in chunks]
    logger.info("Encoding %d chunks …", len(texts))
    t0 = time.perf_counter()
    embeddings = model.encode(
        texts,
        convert_to_numpy=True,
        show_progress_bar=True,
        normalize_embeddings=True,   # unit-norm → cosine sim == dot product
    )
    logger.info("Encoding complete in %.1f s.", time.perf_counter() - t0)

    # Ensure float32 for compact storage
    embeddings = embeddings.astype(np.float32)

    meta = [
        {"chunk_id": c.chunk_id, "crop": c.crop, "section": c.section}
        for c in chunks
    ]
    return embeddings, meta


# ---------------------------------------------------------------------------
# Step 4 — Persist indexes
# ---------------------------------------------------------------------------

def save_indexes(
    chunks: list[Chunk],
    bm25_index: BM25Okapi,
    embeddings: np.ndarray,
    embedding_meta: list[dict],
    index_dir: Path = INDEX_DIR,
) -> None:
    """Write all four artefacts to *index_dir*, creating it if needed."""
    index_dir.mkdir(parents=True, exist_ok=True)

    # 1. Chunks JSON
    chunks_data = [c._asdict() for c in chunks]
    with open(index_dir / "chunks.json", "w", encoding="utf-8") as fh:
        json.dump(chunks_data, fh, ensure_ascii=False, indent=2)
    logger.info("Saved chunks.json (%d chunks).", len(chunks_data))

    # 2. BM25 pickle
    with open(index_dir / "bm25.pkl", "wb") as fh:
        pickle.dump(bm25_index, fh, protocol=pickle.HIGHEST_PROTOCOL)
    logger.info("Saved bm25.pkl.")

    # 3. Embeddings NumPy array
    np.save(str(index_dir / "embeddings.npy"), embeddings)
    logger.info(
        "Saved embeddings.npy  shape=%s  dtype=%s.",
        embeddings.shape,
        embeddings.dtype,
    )

    # 4. Embedding metadata
    with open(index_dir / "embedding_meta.json", "w", encoding="utf-8") as fh:
        json.dump(embedding_meta, fh, ensure_ascii=False, indent=2)
    logger.info("Saved embedding_meta.json.")


# ---------------------------------------------------------------------------
# Entrypoint
# ---------------------------------------------------------------------------

def main() -> int:
    """Run the full ingestion pipeline. Returns 0 on success, 1 on failure."""
    # Verify the knowledge base file exists
    if not KB_PATH.is_file():
        logger.error("Knowledge base not found at: %s", KB_PATH)
        return 1

    logger.info("Reading knowledge base from: %s", KB_PATH)
    kb_text = KB_PATH.read_text(encoding="utf-8")

    # Step 1 — Parse
    try:
        chunks = parse_chunks(kb_text)
    except ValueError as exc:
        logger.error("Chunking failed: %s", exc)
        return 1

    # Step 2 — BM25
    bm25_index = build_bm25_index(chunks)

    # Step 3 — Vectors
    embeddings, embedding_meta = build_vector_index(chunks)

    # Step 4 — Save
    save_indexes(chunks, bm25_index, embeddings, embedding_meta)

    logger.info("Ingestion complete. Indexes saved to: %s", INDEX_DIR)
    return 0


if __name__ == "__main__":
    sys.exit(main())
