import sys
import types

# Inject fake config like the tests do
_fake_config = types.ModuleType("config")
_fake_config.LLM_API_KEY = "test-api-key"
_fake_config.LLM_API_ENDPOINT = "https://api.openai.com/v1"
_fake_config.LLM_MODEL_NAME = "gpt-4o-mini"
_fake_config.TRANSLATION_API_KEY = ""
_fake_config.TRANSLATION_API_ENDPOINT = ""
sys.modules.setdefault("config", _fake_config)

from translation import LOCALIZATION

hi_entry = LOCALIZATION.get("hi", {})
print("Hindi entry keys:", list(hi_entry.keys()))
print("out_of_scope_refusal:", repr(hi_entry.get("out_of_scope_refusal", "NOT FOUND")))

# Now test get_system_prompt
from ipm_engine import get_system_prompt
prompt = get_system_prompt("hi")
print("\nHindi prompt snippet (refusal area):")
idx = prompt.find("OUT-OF-SCOPE")
if idx >= 0:
    print(prompt[idx:idx+200])
