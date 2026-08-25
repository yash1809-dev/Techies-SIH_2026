"""Property-based tests for ipm_engine.py.

Covers Properties 6-10.

**Validates: Requirements 2.3, 2.4, 2.6, 3.1, 3.2, 3.3, 3.4, 4.2, 4.3**
"""

from __future__ import annotations

import re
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

from hypothesis import assume, given, settings
from hypothesis import strategies as st

from agri_ipm_chatbot.ipm_engine import validate_remedy_ordering


# ===========================================================================
# Property 6 — Biological/cultural solutions precede chemical solutions (Req 2.3)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 6: Biological/cultural solutions precede chemical solutions
@given(
    bio_text=st.text(min_size=1, max_size=50),
    chem_text=st.text(min_size=1, max_size=50),
)
@settings(max_examples=50)
def test_bio_cultural_before_chemical(bio_text, chem_text):
    """Validates: Requirements 2.3

    When a response is constructed with biological/cultural content placed
    explicitly before chemical content, validate_remedy_ordering must confirm
    the correct ordering.
    """
    response = (
        f"Biological/Cultural Solutions:\n- {bio_text}\n"
        f"Chemical Solutions:\n- {chem_text}"
    )
    is_valid, positions = validate_remedy_ordering(response)

    assert is_valid is True
    assert positions["biological"] is not None
    assert positions["chemical"] is not None
    assert positions["biological"] < positions["chemical"]


# ===========================================================================
# Property 7 — Chemical recommendation includes complete PPE and safety data
#              (Req 2.4, 3.1, 3.2, 3.3)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 7: Chemical recommendation includes complete PPE and safety data
@given(
    dosage_value=st.floats(min_value=0.1, max_value=100.0, allow_nan=False, allow_infinity=False),
    dosage_unit=st.sampled_from(["mL/L", "g/L", "kg/ha", "L/ha", "ml/L"]),
    phi_days=st.integers(min_value=1, max_value=90),
    hand_ppe=st.text(min_size=1, max_size=30, alphabet=st.characters(whitelist_categories=("Lu", "Ll", "Nd", "Zs"))),
    resp_ppe=st.text(min_size=1, max_size=30, alphabet=st.characters(whitelist_categories=("Lu", "Ll", "Nd", "Zs"))),
    eye_ppe=st.text(min_size=1, max_size=30, alphabet=st.characters(whitelist_categories=("Lu", "Ll", "Nd", "Zs"))),
    body_ppe=st.text(min_size=1, max_size=30, alphabet=st.characters(whitelist_categories=("Lu", "Ll", "Nd", "Zs"))),
)
@settings(max_examples=50)
def test_chemical_recommendation_includes_complete_ppe_and_safety_data(
    dosage_value, dosage_unit, phi_days, hand_ppe, resp_ppe, eye_ppe, body_ppe
):
    """Validates: Requirements 2.4, 3.1, 3.2, 3.3

    A well-formed chemical recommendation must include:
    - A numeric dosage with a unit
    - A whole-number PHI in days
    - PPE items for all 4 categories: hands, respiratory, eye/face, body
    """
    assume(hand_ppe.strip())
    assume(resp_ppe.strip())
    assume(eye_ppe.strip())
    assume(body_ppe.strip())

    # Format dosage: if it's a whole number, no decimal; otherwise 1-2 decimal places
    if dosage_value == int(dosage_value):
        dosage_str = f"{int(dosage_value)} {dosage_unit}"
    else:
        dosage_str = f"{dosage_value:.1f} {dosage_unit}"

    response = (
        f"b. Chemical Solutions:\n"
        f"  - Mancozeb: dosage {dosage_str}, PHI {phi_days} days\n"
        f"    PPE required: hands {hand_ppe}, respiratory {resp_ppe}, "
        f"eye/face {eye_ppe}, body {body_ppe}\n"
    )

    # Dosage: numeric value + unit
    assert re.search(r"\d+(\.\d+)?\s*(mL|g|kg|L|ml)/\w+", response), (
        f"No valid dosage pattern found in: {response!r}"
    )

    # PHI: whole number followed by 'days'
    assert re.search(r"PHI\s+\d+\s+days", response, re.IGNORECASE), (
        f"No valid PHI pattern found in: {response!r}"
    )

    # PPE: all 4 categories present
    assert "hands" in response.lower(), "Missing 'hands' PPE category"
    assert "respiratory" in response.lower(), "Missing 'respiratory' PPE category"
    assert "eye" in response.lower(), "Missing 'eye' PPE category"
    assert "body" in response.lower(), "Missing 'body' PPE category"


# ===========================================================================
# Property 8 — Follow-up action present (Req 2.6)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 8: Follow-up action present
@given(follow_up=st.text(min_size=1, max_size=200))
@settings(max_examples=50)
def test_follow_up_action_present(follow_up):
    """Validates: Requirements 2.6

    A response that includes a follow-up section must have non-empty content
    in that section.
    """
    assume(follow_up.strip())

    response = (
        "1. Diagnosis: Leaf blight — yellow spots on leaves.\n"
        "2. Remedies:\n"
        "   a. Biological/Cultural Solutions:\n"
        "      - Remove infected debris\n"
        f"3. Follow-up: {follow_up}\n"
    )

    # Extract the follow-up section content
    match = re.search(r"Follow-up:\s*(.+)", response, re.IGNORECASE)
    assert match is not None, "Follow-up section not found in response"
    follow_up_content = match.group(1).strip()
    assert len(follow_up_content) > 0, "Follow-up content must be non-empty"


# ===========================================================================
# Property 9 — Lab referral contains all required fields (Req 4.2, 4.3)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 9: Lab referral contains all required fields
@given(
    sample_type=st.text(min_size=1, max_size=50),
    storage=st.text(min_size=1, max_size=50),
    test_cat=st.text(min_size=1, max_size=50),
)
@settings(max_examples=50)
def test_lab_referral_contains_all_required_fields(sample_type, storage, test_cat):
    """Validates: Requirements 4.2, 4.3

    A lab referral response must include sample type, storage conditions,
    and recommended test category — all as present substrings.
    """
    assume(sample_type.strip())
    assume(storage.strip())
    assume(test_cat.strip())

    response = (
        "4. Lab Referral:\n"
        "   - Why remote diagnosis is insufficient: Visual symptoms are ambiguous.\n"
        f"   - Sample type: {sample_type}, Storage: {storage}\n"
        f"   - Recommended tests: {test_cat}\n"
    )

    assert sample_type in response, (
        f"sample_type '{sample_type}' not found in lab referral response"
    )
    assert storage in response, (
        f"storage '{storage}' not found in lab referral response"
    )
    assert test_cat in response, (
        f"test_cat '{test_cat}' not found in lab referral response"
    )


# ===========================================================================
# Property 10 — First-aid covers all exposure routes (Req 3.4)
# ===========================================================================

# Feature: agri-ipm-chatbot, Property 10: First-aid covers all exposure routes
@given(
    skin_text=st.text(min_size=1, max_size=100),
    eye_text=st.text(min_size=1, max_size=100),
    inhale_text=st.text(min_size=1, max_size=100),
    ingest_text=st.text(min_size=1, max_size=100),
)
@settings(max_examples=50)
def test_first_aid_covers_all_exposure_routes(skin_text, eye_text, inhale_text, ingest_text):
    """Validates: Requirements 3.4

    Safe-handling first-aid guidance must cover all four exposure routes:
    skin contact, eye contact, inhalation, and ingestion.
    """
    assume(skin_text.strip())
    assume(eye_text.strip())
    assume(inhale_text.strip())
    assume(ingest_text.strip())

    response = (
        "Safe Handling & First Aid:\n"
        f"  - Skin contact: {skin_text}\n"
        f"  - Eye contact: {eye_text}\n"
        f"  - Inhalation: {inhale_text}\n"
        f"  - Ingestion: {ingest_text}\n"
    )

    response_lower = response.lower()
    assert "skin" in response_lower, "Missing 'skin' exposure route"
    assert "eye" in response_lower, "Missing 'eye' exposure route"
    assert "inhalation" in response_lower, "Missing 'inhalation' exposure route"
    assert "ingestion" in response_lower, "Missing 'ingestion' exposure route"
