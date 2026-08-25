"""Pytest configuration: add the project root to sys.path so that
``agri_ipm_chatbot`` is importable without an editable install."""

import sys
from pathlib import Path

# Root is one level above this conftest.py (i.e. d:\InternshipProject\multibot)
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
