""".env loader; fails fast on missing or empty required environment variables."""

import logging
import os
import sys

from dotenv import load_dotenv

logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Required environment variable names (in declaration order)
# ---------------------------------------------------------------------------
_REQUIRED_VARS = [
    "LLM_API_KEY",
    "LLM_API_ENDPOINT",
    "LLM_MODEL_NAME",
]

# Module-level constants — populated by load_config(), which is called at
# the bottom of this module so they are set before any importer can use them.
TRANSLATION_API_KEY: str = ""
TRANSLATION_API_ENDPOINT: str = ""
LLM_API_KEY: str = ""
LLM_API_ENDPOINT: str = ""
LLM_MODEL_NAME: str = ""
DB_PATH: str = "confirmations.db"


def load_config() -> None:
    """
    Load environment variables from the .env file and populate module-level
    constants.  Calls sys.exit(1) immediately on any of the following:
      - .env file not found
      - A required variable is missing or empty

    Credential *values* are never written to any log or output stream;
    only variable *names* appear in log messages.
    """
    global TRANSLATION_API_KEY, TRANSLATION_API_ENDPOINT
    global LLM_API_KEY, LLM_API_ENDPOINT, LLM_MODEL_NAME, DB_PATH

    # ------------------------------------------------------------------
    # 1. Locate and load the .env file
    # ------------------------------------------------------------------
    dotenv_path = os.path.join(os.getcwd(), ".env")
    found = load_dotenv(dotenv_path=dotenv_path, verbose=False)

    if not found:
        logger.fatal("FATAL: .env file not found. Cannot start application.")
        sys.exit(1)
        return  # unreachable in production; guards test harness where sys.exit is mocked

    # ------------------------------------------------------------------
    # 2. Validate every required variable
    # ------------------------------------------------------------------
    for name in _REQUIRED_VARS:
        value = os.environ.get(name, "")
        if not value or not value.strip():
            logger.fatal(
                "FATAL: Required environment variable '%s' is missing or empty.", name
            )
            sys.exit(1)
            return  # unreachable in production; guards test harness where sys.exit is mocked

    # ------------------------------------------------------------------
    # 3. Assign module-level constants (values, not names, kept private)
    # ------------------------------------------------------------------
    _OPTIONAL_TRANSLATION_VARS = ["TRANSLATION_API_KEY", "TRANSLATION_API_ENDPOINT"]
    _translation_missing = [v for v in _OPTIONAL_TRANSLATION_VARS
                             if not os.environ.get(v, "").strip()]
    if _translation_missing:
        logger.info(
            "Translation API credentials not configured (%s). "
            "Translation will use the local identity mapping.",
            ", ".join(_translation_missing),
        )
    TRANSLATION_API_KEY = os.environ.get("TRANSLATION_API_KEY", "").strip()
    TRANSLATION_API_ENDPOINT = os.environ.get("TRANSLATION_API_ENDPOINT", "").strip()
    LLM_API_KEY = os.environ["LLM_API_KEY"]
    LLM_API_ENDPOINT = os.environ["LLM_API_ENDPOINT"]
    LLM_MODEL_NAME = os.environ["LLM_MODEL_NAME"]

    # DB_PATH is optional; fall back to the default if absent or empty
    db_path_env = os.environ.get("DB_PATH", "").strip()
    DB_PATH = db_path_env if db_path_env else "confirmations.db"


# ---------------------------------------------------------------------------
# Run at import time so that every module that imports config gets constants
# that are already populated and the application fails fast before any UI
# is rendered.
# ---------------------------------------------------------------------------
load_config()
