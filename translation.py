"""Language detection and translation pipeline for the agri-ipm-chatbot.

Responsibilities:
  - Detect the language of incoming farmer text (3 s timeout).
  - Translate farmer text → English before IPM processing (5 s timeout).
  - Translate English IPM response → farmer language (5 s timeout).
  - Cache the detected language in Streamlit session_state so re-detection is
    skipped for every subsequent message in the same session.

All API calls are wrapped with concurrent.futures.ThreadPoolExecutor to enforce
hard timeouts without blocking the main thread indefinitely.
"""

from __future__ import annotations

import concurrent.futures
import logging
from dataclasses import dataclass
from typing import Any

import requests

import config

logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Public constants
# ---------------------------------------------------------------------------

#: The 17 BCP-47 language codes accepted by this application (Req 1.1, 1.4).
SUPPORTED_LANGUAGE_CODES: frozenset[str] = frozenset({
    "en",   # English
    "hi",   # Hindi
    "bn",   # Bengali
    "te",   # Telugu
    "mr",   # Marathi
    "ta",   # Tamil
    "ur",   # Urdu
    "gu",   # Gujarati
    "kn",   # Kannada
    "or",   # Odia
    "ml",   # Malayalam
    "pa",   # Punjabi
    "as",   # Assamese
    "ks",   # Kashmiri
    "kok",  # Konkani
    "ne",   # Nepali
    "sa",   # Sanskrit
})

TRANSLATION_API_AVAILABLE: bool = bool(config.TRANSLATION_API_KEY)
# Evaluated once at module import time; never reassigned.

# Session state key used to store (and later retrieve) the detected language
# for a conversation session.
SESSION_LANGUAGE_KEY = "session_language_code"

# ---------------------------------------------------------------------------
# Localization dictionary — native-script UI strings for all 17 languages
# ---------------------------------------------------------------------------

LOCALIZATION: dict[str, dict[str, str]] = {
    "en": {
        "page_title":                  "Agricultural IPM Advisor",
        "input_placeholder":           "Type your question here",
        "send_button":                 "Send",
        "chatbot_header":              "IPM Advisor",
        "farmer_label":                "Farmer",
        "spinner_text":                "Analysing your question...",
        "error_language_undetectable": "Could not detect your language. Please try again.",
        "error_language_unsupported":  "This language is not supported. Please select another.",
        "error_translation_timeout":   "Translation is taking too long. Please try again.",
        "error_llm_timeout":           "The advisor is unavailable. Please try again.",
        "error_history_display":       "Conversation history could not be displayed. Please refresh.",
        "sidebar_label":               "English",
        "out_of_scope_refusal":        "I can only assist with agricultural IPM topics.",
        "region_selector_label":       "Select Field Region",
        "weather_unavailable":         "Weather unavailable",
    },
    "hi": {
        "page_title":                  "कृषि IPM सलाहकार",
        "input_placeholder":           "अपना प्रश्न यहाँ लिखें",
        "send_button":                 "भेजें",
        "chatbot_header":              "IPM सलाहकार",
        "farmer_label":                "किसान",
        "spinner_text":                "आपका प्रश्न विश्लेषण हो रहा है...",
        "error_language_undetectable": "आपकी भाषा पहचानी नहीं जा सकी। कृपया पुनः प्रयास करें।",
        "error_language_unsupported":  "यह भाषा समर्थित नहीं है। कृपया दूसरी भाषा चुनें।",
        "error_translation_timeout":   "अनुवाद में बहुत समय लग रहा है। कृपया पुनः प्रयास करें।",
        "error_llm_timeout":           "सलाहकार अभी उपलब्ध नहीं है। कृपया पुनः प्रयास करें।",
        "error_history_display":       "बातचीत का इतिहास प्रदर्शित नहीं हो सका। कृपया पृष्ठ ताज़ा करें।",
        "sidebar_label":               "हिन्दी",
        "out_of_scope_refusal":        "मैं केवल कृषि IPM विषयों में सहायता कर सकता हूँ।",
        "region_selector_label":       "क्षेत्र चुनें",
        "weather_unavailable":         "मौसम अनुपलब्ध",
    },
    "bn": {
        "page_title":                  "কৃষি IPM উপদেষ্টা",
        "input_placeholder":           "আপনার প্রশ্ন এখানে লিখুন",
        "send_button":                 "পাঠান",
        "chatbot_header":              "IPM উপদেষ্টা",
        "farmer_label":                "কৃষক",
        "spinner_text":                "আপনার প্রশ্ন বিশ্লেষণ করা হচ্ছে...",
        "error_language_undetectable": "আপনার ভাষা সনাক্ত করা যায়নি। আবার চেষ্টা করুন।",
        "error_language_unsupported":  "এই ভাষাটি সমর্থিত নয়। অন্য ভাষা বেছে নিন।",
        "error_translation_timeout":   "অনুবাদে অনেক সময় লাগছে। আবার চেষ্টা করুন।",
        "error_llm_timeout":           "উপদেষ্টা এখন উপলব্ধ নেই। আবার চেষ্টা করুন।",
        "error_history_display":       "কথোপকথনের ইতিহাস প্রদর্শন করা যায়নি। পৃষ্ঠাটি রিফ্রেশ করুন।",
        "sidebar_label":               "বাংলা",
        "out_of_scope_refusal":        "আমি শুধুমাত্র কৃষি IPM বিষয়ে সহায়তা করতে পারি।",
        "region_selector_label":       "অঞ্চল নির্বাচন করুন",
        "weather_unavailable":         "আবহাওয়া অনুপলব্ধ",
    },
    "te": {
        "page_title":                  "వ్యవసాయ IPM సలహాదారు",
        "input_placeholder":           "మీ ప్రశ్నను ఇక్కడ టైప్ చేయండి",
        "send_button":                 "పంపు",
        "chatbot_header":              "IPM సలహాదారు",
        "farmer_label":                "రైతు",
        "spinner_text":                "మీ ప్రశ్నను విశ్లేషిస్తున్నాం...",
        "error_language_undetectable": "మీ భాషను గుర్తించడం సాధ్యం కాలేదు. దయచేసి మళ్ళీ ప్రయత్నించండి.",
        "error_language_unsupported":  "ఈ భాష మద్దతు లేదు. దయచేసి మరొక భాషను ఎంచుకోండి.",
        "error_translation_timeout":   "అనువాదం చాలా సమయం తీసుకుంటోంది. దయచేసి మళ్ళీ ప్రయత్నించండి.",
        "error_llm_timeout":           "సలహాదారు అందుబాటులో లేరు. దయచేసి మళ్ళీ ప్రయత్నించండి.",
        "error_history_display":       "సంభాషణ చరిత్రను చూపించడం సాధ్యం కాలేదు. దయచేసి రిఫ్రెష్ చేయండి.",
        "sidebar_label":               "తెలుగు",
        "out_of_scope_refusal":        "నేను వ్యవసాయ IPM అంశాలలో మాత్రమే సహాయం చేయగలను.",
        "region_selector_label":       "ప్రాంతం ఎంచుకోండి",
        "weather_unavailable":         "వాతావరణం అందుబాటులో లేదు",
    },
    "mr": {
        "page_title":                  "कृषी IPM सल्लागार",
        "input_placeholder":           "आपला प्रश्न येथे टाइप करा",
        "send_button":                 "पाठवा",
        "chatbot_header":              "IPM सल्लागार",
        "farmer_label":                "शेतकरी",
        "spinner_text":                "आपल्या प्रश्नाचे विश्लेषण होत आहे...",
        "error_language_undetectable": "आपली भाषा ओळखता आली नाही. कृपया पुन्हा प्रयत्न करा.",
        "error_language_unsupported":  "ही भाषा समर्थित नाही. कृपया दुसरी भाषा निवडा.",
        "error_translation_timeout":   "भाषांतरास जास्त वेळ लागत आहे. कृपया पुन्हा प्रयत्न करा.",
        "error_llm_timeout":           "सल्लागार सध्या उपलब्ध नाही. कृपया पुन्हा प्रयत्न करा.",
        "error_history_display":       "संभाषण इतिहास दाखवता आला नाही. कृपया पृष्ठ रिफ्रेश करा.",
        "sidebar_label":               "मराठी",
        "out_of_scope_refusal":        "मी केवल कृषी IPM विषयांमध्ये मदत करू शकतो.",
        "region_selector_label":       "क्षेत्र निवडा",
        "weather_unavailable":         "हवामान अनुपलब्ध",
    },
    "ta": {
        "page_title":                  "விவசாய IPM ஆலோசகர்",
        "input_placeholder":           "உங்கள் கேள்வியை இங்கே தட்டச்சு செய்யுங்கள்",
        "send_button":                 "அனுப்பு",
        "chatbot_header":              "IPM ஆலோசகர்",
        "farmer_label":                "விவசாயி",
        "spinner_text":                "உங்கள் கேள்வியை பகுப்பாய்வு செய்கிறோம்...",
        "error_language_undetectable": "உங்கள் மொழியை கண்டறிய முடியவில்லை. மீண்டும் முயற்சிக்கவும்.",
        "error_language_unsupported":  "இந்த மொழி ஆதரிக்கப்படவில்லை. வேறு மொழியை தேர்ந்தெடுக்கவும்.",
        "error_translation_timeout":   "மொழிபெயர்ப்பு அதிக நேரம் எடுக்கிறது. மீண்டும் முயற்சிக்கவும்.",
        "error_llm_timeout":           "ஆலோசகர் கிடைக்கவில்லை. மீண்டும் முயற்சிக்கவும்.",
        "error_history_display":       "உரையாடல் வரலாற்றை காட்ட முடியவில்லை. பக்கத்தை புதுப்பிக்கவும்.",
        "sidebar_label":               "தமிழ்",
        "out_of_scope_refusal":        "என்னால் விவசாய IPM தலைப்புகளில் மட்டுமே உதவ முடியும்.",
        "region_selector_label":       "பகுதியை தேர்ந்தெடுங்கள்",
        "weather_unavailable":         "வானிலை கிடைக்கவில்லை",
    },
    "ur": {
        "page_title":                  "زرعی IPM مشیر",
        "input_placeholder":           "اپنا سوال یہاں لکھیں",
        "send_button":                 "بھیجیں",
        "chatbot_header":              "IPM مشیر",
        "farmer_label":                "کسان",
        "spinner_text":                "آپ کے سوال کا تجزیہ ہو رہا ہے...",
        "error_language_undetectable": "آپ کی زبان شناخت نہیں ہو سکی۔ براہ کرم دوبارہ کوشش کریں۔",
        "error_language_unsupported":  "یہ زبان معاون نہیں ہے۔ براہ کرم دوسری زبان منتخب کریں۔",
        "error_translation_timeout":   "ترجمہ میں بہت وقت لگ رہا ہے۔ براہ کرم دوبارہ کوشش کریں۔",
        "error_llm_timeout":           "مشیر ابھی دستیاب نہیں ہے۔ براہ کرم دوبارہ کوشش کریں۔",
        "error_history_display":       "گفتگو کی تاریخ دکھانا ممکن نہیں ہوا۔ براہ کرم صفحہ تازہ کریں۔",
        "sidebar_label":               "اردو",
        "out_of_scope_refusal":        "میں صرف زرعی IPM موضوعات میں مدد کر سکتا ہوں۔",
        "region_selector_label":       "علاقہ منتخب کریں",
        "weather_unavailable":         "موسم دستیاب نہیں",
    },
    "gu": {
        "page_title":                  "કૃષિ IPM સલાહકાર",
        "input_placeholder":           "તમારો પ્રશ્ન અહીં લખો",
        "send_button":                 "મોકલો",
        "chatbot_header":              "IPM સલાહકાર",
        "farmer_label":                "ખેડૂત",
        "spinner_text":                "તમારા પ્રશ્નનું વિશ્લેષણ થઈ રહ્યું છે...",
        "error_language_undetectable": "તમારી ભાષા ઓળખી શકાઈ નહીં. કૃપા કરીને ફરી પ્રયાસ કરો.",
        "error_language_unsupported":  "આ ભાષા સમર્થિત નથી. કૃપા કરીને બીજી ભાષા પસંદ કરો.",
        "error_translation_timeout":   "અનુવાદ ઘણો સમય લઈ રહ્યો છે. કૃપા કરીને ફરી પ્રયાસ કરો.",
        "error_llm_timeout":           "સલાહકાર અત્યારે ઉપલબ્ધ નથી. કૃપા કરીને ફરી પ્રયાસ કરો.",
        "error_history_display":       "વાર્તાલાપ ઇતિહાસ દર્શાવી શકાયો નહીં. કૃપા કરીને પૃષ્ઠ રિફ્રેશ કરો.",
        "sidebar_label":               "ગુજરાતી",
        "out_of_scope_refusal":        "હું ફક્ત કૃષિ IPM વિષયોમાં સહાય કરી શકું છું.",
        "region_selector_label":       "વિસ્તાર પસંદ કરો",
        "weather_unavailable":         "હવામાન અનુપલબ્ધ",
    },
    "kn": {
        "page_title":                  "ಕೃಷಿ IPM ಸಲಹೆಗಾರ",
        "input_placeholder":           "ನಿಮ್ಮ ಪ್ರಶ್ನೆಯನ್ನು ಇಲ್ಲಿ ಟೈಪ್ ಮಾಡಿ",
        "send_button":                 "ಕಳುಹಿಸು",
        "chatbot_header":              "IPM ಸಲಹೆಗಾರ",
        "farmer_label":                "ರೈತ",
        "spinner_text":                "ನಿಮ್ಮ ಪ್ರಶ್ನೆಯನ್ನು ವಿಶ್ಲೇಷಿಸಲಾಗುತ್ತಿದೆ...",
        "error_language_undetectable": "ನಿಮ್ಮ ಭಾಷೆಯನ್ನು ಪತ್ತೆ ಮಾಡಲು ಸಾಧ್ಯವಾಗಲಿಲ್ಲ. ದಯವಿಟ್ಟು ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.",
        "error_language_unsupported":  "ಈ ಭಾಷೆ ಬೆಂಬಲಿತವಾಗಿಲ್ಲ. ದಯವಿಟ್ಟು ಬೇರೆ ಭಾಷೆ ಆಯ್ಕೆಮಾಡಿ.",
        "error_translation_timeout":   "ಅನುವಾದವು ತುಂಬಾ ಸಮಯ ತೆಗೆದುಕೊಳ್ಳುತ್ತಿದೆ. ದಯವಿಟ್ಟು ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.",
        "error_llm_timeout":           "ಸಲಹೆಗಾರರು ಲಭ್ಯವಿಲ್ಲ. ದಯವಿಟ್ಟು ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ.",
        "error_history_display":       "ಸಂಭಾಷಣೆಯ ಇತಿಹಾಸ ತೋರಿಸಲು ಸಾಧ್ಯವಾಗಲಿಲ್ಲ. ದಯವಿಟ್ಟು ಪುಟ ರಿಫ್ರೆಶ್ ಮಾಡಿ.",
        "sidebar_label":               "ಕನ್ನಡ",
        "out_of_scope_refusal":        "ನಾನು ಕೇವಲ ಕೃಷಿ IPM ವಿಷಯಗಳಲ್ಲಿ ಮಾತ್ರ ಸಹಾಯ ಮಾಡಬಲ್ಲೆ.",
        "region_selector_label":       "ಪ್ರದೇಶ ಆಯ್ಕೆಮಾಡಿ",
        "weather_unavailable":         "ಹವಾಮಾನ ಲಭ್ಯವಿಲ್ಲ",
    },
    "or": {
        "page_title":                  "କୃଷି IPM ପରାମର୍ଶଦାତା",
        "input_placeholder":           "ଆପଣଙ୍କ ପ୍ରଶ୍ନ ଏଠାରେ ଟାଇପ୍ କରନ୍ତୁ",
        "send_button":                 "ପଠାନ୍ତୁ",
        "chatbot_header":              "IPM ପରାମର୍ଶଦାତା",
        "farmer_label":                "କୃଷକ",
        "spinner_text":                "ଆପଣଙ୍କ ପ୍ରଶ୍ନ ବିଶ୍ଳେଷଣ ହେଉଛି...",
        "error_language_undetectable": "ଆପଣଙ୍କ ଭାଷା ଚିହ୍ନଟ ହୋଇ ପାରିଲା ନାହିଁ। ଦୟାକରି ପୁନଃ ଚେଷ୍ଟା କରନ୍ତୁ।",
        "error_language_unsupported":  "ଏହି ଭାଷା ସମର୍ଥିତ ନୁହେଁ। ଦୟାକରି ଅନ୍ୟ ଭାଷା ବାଛନ୍ତୁ।",
        "error_translation_timeout":   "ଅନୁବାଦ ଅଧିକ ସମୟ ନେଉଛି। ଦୟାକରି ପୁନଃ ଚେଷ୍ଟା କରନ୍ତୁ।",
        "error_llm_timeout":           "ପରାମର୍ଶଦାତା ଏବେ ଉପଲବ୍ଧ ନାହାନ୍ତି। ଦୟାକରି ପୁନଃ ଚେଷ୍ଟା କରନ୍ତୁ।",
        "error_history_display":       "ବାର୍ତ୍ତାଳାପ ଇତିହାସ ଦେଖାଯାଇ ପାରୁ ନାହିଁ। ଦୟାକରି ପୃଷ୍ଠା ସତେଜ କରନ୍ତୁ।",
        "sidebar_label":               "ଓଡ଼ିଆ",
        "out_of_scope_refusal":        "ମୁଁ କେବଳ କୃଷି IPM ବିଷୟଗୁଡ଼ିକରେ ସାହାଯ୍ୟ କରିପାରିବି।",
        "region_selector_label":       "ଅଞ୍ଚଳ ବାଛନ୍ତୁ",
        "weather_unavailable":         "ପାଣିପାଗ ଅନୁପଲବ୍ଧ",
    },
    "ml": {
        "page_title":                  "കാർഷിക IPM ഉപദേഷ്ടാവ്",
        "input_placeholder":           "നിങ്ങളുടെ ചോദ്യം ഇവിടെ ടൈപ്പ് ചെയ്യൂ",
        "send_button":                 "അയയ്ക്കുക",
        "chatbot_header":              "IPM ഉപദേഷ്ടാവ്",
        "farmer_label":                "കർഷകൻ",
        "spinner_text":                "നിങ്ങളുടെ ചോദ്യം വിശകലനം ചെയ്യുന്നു...",
        "error_language_undetectable": "നിങ്ങളുടെ ഭാഷ തിരിച്ചറിയാൻ കഴിഞ്ഞില്ല. ദയവായി വീണ്ടും ശ്രമിക്കൂ.",
        "error_language_unsupported":  "ഈ ഭാഷ പിന്തുണയ്ക്കുന്നില്ല. ദയവായി മറ്റൊരു ഭാഷ തിരഞ്ഞെടുക്കൂ.",
        "error_translation_timeout":   "വിവർത്തനം ദീർഘനേരം എടുക്കുന്നു. ദയവായി വീണ്ടും ശ്രമിക്കൂ.",
        "error_llm_timeout":           "ഉപദേഷ്ടാവ് ലഭ്യമല്ല. ദയവായി വീണ്ടും ശ്രമിക്കൂ.",
        "error_history_display":       "സംഭാഷണ ചരിത്രം പ്രദർശിപ്പിക്കാൻ കഴിഞ്ഞില്ല. ദയവായി പേജ് പുതുക്കൂ.",
        "sidebar_label":               "മലയാളം",
        "out_of_scope_refusal":        "എനിക്ക് കാർഷിക IPM വിഷയങ്ങളിൽ മാത്രമേ സഹായിക്കാൻ കഴിയൂ.",
        "region_selector_label":       "പ്രദേശം തിരഞ്ഞെടുക്കൂ",
        "weather_unavailable":         "കാലാവസ്ഥ ലഭ്യമല്ല",
    },
    "pa": {
        "page_title":                  "ਖੇਤੀ IPM ਸਲਾਹਕਾਰ",
        "input_placeholder":           "ਆਪਣਾ ਸਵਾਲ ਇੱਥੇ ਲਿਖੋ",
        "send_button":                 "ਭੇਜੋ",
        "chatbot_header":              "IPM ਸਲਾਹਕਾਰ",
        "farmer_label":                "ਕਿਸਾਨ",
        "spinner_text":                "ਤੁਹਾਡੇ ਸਵਾਲ ਦਾ ਵਿਸ਼ਲੇਸ਼ਣ ਹੋ ਰਿਹਾ ਹੈ...",
        "error_language_undetectable": "ਤੁਹਾਡੀ ਭਾਸ਼ਾ ਪਛਾਣੀ ਨਹੀਂ ਜਾ ਸਕੀ। ਕਿਰਪਾ ਕਰਕੇ ਦੁਬਾਰਾ ਕੋਸ਼ਿਸ਼ ਕਰੋ।",
        "error_language_unsupported":  "ਇਹ ਭਾਸ਼ਾ ਸਮਰਥਿਤ ਨਹੀਂ ਹੈ। ਕਿਰਪਾ ਕਰਕੇ ਕੋਈ ਹੋਰ ਭਾਸ਼ਾ ਚੁਣੋ।",
        "error_translation_timeout":   "ਅਨੁਵਾਦ ਵਿੱਚ ਬਹੁਤ ਸਮਾਂ ਲੱਗ ਰਿਹਾ ਹੈ। ਕਿਰਪਾ ਕਰਕੇ ਦੁਬਾਰਾ ਕੋਸ਼ਿਸ਼ ਕਰੋ।",
        "error_llm_timeout":           "ਸਲਾਹਕਾਰ ਹੁਣ ਉਪਲਬਧ ਨਹੀਂ ਹੈ। ਕਿਰਪਾ ਕਰਕੇ ਦੁਬਾਰਾ ਕੋਸ਼ਿਸ਼ ਕਰੋ।",
        "error_history_display":       "ਗੱਲਬਾਤ ਦਾ ਇਤਿਹਾਸ ਦਿਖਾਇਆ ਨਹੀਂ ਜਾ ਸਕਿਆ। ਕਿਰਪਾ ਕਰਕੇ ਪੰਨਾ ਤਾਜ਼ਾ ਕਰੋ।",
        "sidebar_label":               "ਪੰਜਾਬੀ",
        "out_of_scope_refusal":        "ਮੈਂ ਸਿਰਫ਼ ਖੇਤੀ IPM ਵਿਸ਼ਿਆਂ ਵਿੱਚ ਸਹਾਇਤਾ ਕਰ ਸਕਦਾ ਹਾਂ।",
        "region_selector_label":       "ਖੇਤਰ ਚੁਣੋ",
        "weather_unavailable":         "ਮੌਸਮ ਉਪਲਬਧ ਨਹੀਂ",
    },
    "as": {
        "page_title":                  "কৃষি IPM পৰামৰ্শদাতা",
        "input_placeholder":           "আপোনাৰ প্ৰশ্ন ইয়াত লিখক",
        "send_button":                 "পঠাওক",
        "chatbot_header":              "IPM পৰামৰ্শদাতা",
        "farmer_label":                "কৃষক",
        "spinner_text":                "আপোনাৰ প্ৰশ্ন বিশ্লেষণ কৰা হৈছে...",
        "error_language_undetectable": "আপোনাৰ ভাষা চিনাক্ত কৰিব পৰা নগ'ল। অনুগ্ৰহ কৰি পুনৰ চেষ্টা কৰক।",
        "error_language_unsupported":  "এই ভাষাটো সমৰ্থিত নহয়। অনুগ্ৰহ কৰি আন ভাষা বাছক।",
        "error_translation_timeout":   "অনুবাদত বহুত সময় লাগিছে। অনুগ্ৰহ কৰি পুনৰ চেষ্টা কৰক।",
        "error_llm_timeout":           "পৰামৰ্শদাতা এতিয়া উপলব্ধ নহয়। অনুগ্ৰহ কৰি পুনৰ চেষ্টা কৰক।",
        "error_history_display":       "কথোপকথনৰ ইতিহাস দেখুৱাব পৰা নগ'ল। অনুগ্ৰহ কৰি পৃষ্ঠা সতেজ কৰক।",
        "sidebar_label":               "অসমীয়া",
        "out_of_scope_refusal":        "মই কেৱল কৃষি IPM বিষয়সমূহত সহায় কৰিব পাৰোঁ।",
        "region_selector_label":       "অঞ্চল বাছক",
        "weather_unavailable":         "বতৰ অনুপলব্ধ",
    },
    "ks": {
        "page_title":                  "زٲرعی IPM صٲلح کار",
        "input_placeholder":           "اپنٕ سوال ییتھ لیکھو",
        "send_button":                 "وٲژنٕ",
        "chatbot_header":              "IPM صٲلح کار",
        "farmer_label":                "ہاریوو",
        "spinner_text":                "تہٕندس سوالس تجزیہ ہوان چھُ...",
        "error_language_undetectable": "تہٕندۍ زبان پَچھان نہ ہوی۔ مہربٲنی کرِتھ دوبارہ کوشش کرو۔",
        "error_language_unsupported":  "یہ زبان مدد نہ کران۔ مہربٲنی کرِتھ بییہ زبان ژانٛڈو۔",
        "error_translation_timeout":   "تَرجمس زیادہ وقت لاگان چھُ۔ مہربٲنی کرِتھ دوبارہ کوشش کرو۔",
        "error_llm_timeout":           "صٲلح کار ابی موجود نہ چھُ۔ مہربٲنی کرِتھ دوبارہ کوشش کرو۔",
        "error_history_display":       "گفتگو یی تاریخ دکھاوُن ممکن نہ اوس۔ مہربٲنی کرِتھ پیج تازہ کرو۔",
        "sidebar_label":               "کٲشُر",
        "out_of_scope_refusal":        "مے صرف زٲرعی IPM موضوعاتہِ مدد کٔری سکتۄس۔",
        "region_selector_label":       "علاقہ ژانٛڈو",
        "weather_unavailable":         "موسم موجود نہ چھُ",
    },
    "kok": {
        "page_title":                  "शेती IPM सल्लागार",
        "input_placeholder":           "तुमचो प्रस्न हांगा बरयात",
        "send_button":                 "धाडात",
        "chatbot_header":              "IPM सल्लागार",
        "farmer_label":                "शेतकार",
        "spinner_text":                "तुमचो प्रस्न विश्लेषण जावन आसा...",
        "error_language_undetectable": "तुमची भास वळखूंक जालीना। उपकार करून परतून यत्न करात।",
        "error_language_unsupported":  "ही भास आदार दिना। उपकार करून दुसरी भास निवडात।",
        "error_translation_timeout":   "भाशांतराक चड वेळ लागतालो. उपकार करून परतून यत्न करात।",
        "error_llm_timeout":           "सल्लागार आतां उपलब्ध ना. उपकार करून परतून यत्न करात।",
        "error_history_display":       "संवाद इतिहास दाखोवंक जालो नाय। उपकार करून पान रिफ्रेश करात।",
        "sidebar_label":               "कोंकणी",
        "out_of_scope_refusal":        "हांव फक्त शेती IPM विशयांनी मदत करूंक शकतां।",
        "region_selector_label":       "विभाग निवडात",
        "weather_unavailable":         "हवामान उपलब्ध ना",
    },
    "ne": {
        "page_title":                  "कृषि IPM सल्लाहकार",
        "input_placeholder":           "आफ्नो प्रश्न यहाँ टाइप गर्नुहोस्",
        "send_button":                 "पठाउनुहोस्",
        "chatbot_header":              "IPM सल्लाहकार",
        "farmer_label":                "किसान",
        "spinner_text":                "तपाईंको प्रश्न विश्लेषण हुँदैछ...",
        "error_language_undetectable": "तपाईंको भाषा पहिचान गर्न सकिएन। कृपया पुनः प्रयास गर्नुहोस्।",
        "error_language_unsupported":  "यो भाषा समर्थित छैन। कृपया अर्को भाषा छान्नुहोस्।",
        "error_translation_timeout":   "अनुवादमा धेरै समय लागिरहेको छ। कृपया पुनः प्रयास गर्नुहोस्।",
        "error_llm_timeout":           "सल्लाहकार अहिले उपलब्ध छैन। कृपया पुनः प्रयास गर्नुहोस्।",
        "error_history_display":       "कुराकानी इतिहास देखाउन सकिएन। कृपया पृष्ठ ताजा गर्नुहोस्।",
        "sidebar_label":               "नेपाली",
        "out_of_scope_refusal":        "म केवल कृषि IPM विषयहरूमा सहायता गर्न सक्छु।",
        "region_selector_label":       "क्षेत्र छान्नुहोस्",
        "weather_unavailable":         "मौसम अनुपलब्ध",
    },
    "sa": {
        "page_title":                  "कृषि IPM परामर्शदाता",
        "input_placeholder":           "स्वस्य प्रश्नं अत्र लिखतु",
        "send_button":                 "प्रेषयतु",
        "chatbot_header":              "IPM परामर्शदाता",
        "farmer_label":                "कृषकः",
        "spinner_text":                "भवतः प्रश्नस्य विश्लेषणं भवति...",
        "error_language_undetectable": "भवतः भाषा ज्ञातुं न शक्यते। कृपया पुनः प्रयत्नं करोतु।",
        "error_language_unsupported":  "इयं भाषा समर्थिता नास्ति। कृपया अन्यां भाषां चिनोतु।",
        "error_translation_timeout":   "अनुवादे अत्यधिकः समयः व्यतीतः। कृपया पुनः प्रयत्नं करोतु।",
        "error_llm_timeout":           "परामर्शदाता इदानीं अनुपलब्धः। कृपया पुनः प्रयत्नं करोतु।",
        "error_history_display":       "संवादस्य इतिहासः प्रदर्शितुं न शक्यते। कृपया पृष्ठं पुनर्लोडयतु।",
        "sidebar_label":               "संस्कृतम्",
        "out_of_scope_refusal":        "अहं केवलं कृषि-IPM विषयेषु सहायतां कर्तुं शक्नोमि।",
        "region_selector_label":       "क्षेत्रं चिनोतु",
        "weather_unavailable":         "वातावरणम् अनुपलब्धम्",
    },
}

# ---------------------------------------------------------------------------
# Data classes
# ---------------------------------------------------------------------------


@dataclass
class DetectionResult:
    """Result returned by :func:`detect_language`.

    Attributes:
        language_code: BCP-47 language tag, e.g. ``"hi"``, ``"ta"``, ``"en"``.
        confidence:    Detection confidence in the range ``[0.0, 1.0]``.
    """

    language_code: str
    confidence: float


# ---------------------------------------------------------------------------
# Exception hierarchy
# ---------------------------------------------------------------------------


class TranslationError(Exception):
    """Base class for all translation-pipeline errors."""


class UndetectableLanguageError(TranslationError):
    """Raised when language detection returns confidence < 0.80 (Req 1.3)."""


class UnsupportedLanguageError(TranslationError):
    """Raised when the detected language is not in SUPPORTED_LANGUAGE_CODES (Req 1.4)."""


class TranslationTimeoutError(TranslationError):
    """Raised when an API call exceeds its configured timeout (Req 1.2, 1.5, 1.6)."""


# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

_DETECTION_TIMEOUT_SECONDS = 3
_TRANSLATION_TIMEOUT_SECONDS = 5

# Minimum confidence score required to accept a language detection result.
_MIN_CONFIDENCE = 0.80


def _call_with_timeout(fn, timeout_seconds: float, *args: Any, **kwargs: Any) -> Any:
    """Run *fn* in a thread pool and raise :class:`TranslationTimeoutError` if it
    does not complete within *timeout_seconds*.

    This is the single choke-point for all external API calls so that the main
    Streamlit thread is never blocked indefinitely.
    """
    with concurrent.futures.ThreadPoolExecutor(max_workers=1) as executor:
        future = executor.submit(fn, *args, **kwargs)
        try:
            return future.result(timeout=timeout_seconds)
        except concurrent.futures.TimeoutError as exc:
            raise TranslationTimeoutError(
                f"API call did not complete within {timeout_seconds}s."
            ) from exc


def _detect_language_api(text: str) -> DetectionResult:
    """Perform the actual HTTP request to the detection endpoint.

    Expected response JSON (LibreTranslate / Google Translate V2 style):
    ::

        [{"language": "hi", "confidence": 0.95}]

    or::

        {"detections": [{"language": "hi", "confidence": 0.95}]}

    The implementation tries both shapes to be flexible with real-world APIs.
    """
    url = f"{config.TRANSLATION_API_ENDPOINT.rstrip('/')}/detect"
    headers = {"Content-Type": "application/json"}
    payload: dict[str, Any] = {
        "q": text,
        "api_key": config.TRANSLATION_API_KEY,
    }

    response = requests.post(url, json=payload, headers=headers, timeout=_DETECTION_TIMEOUT_SECONDS)
    response.raise_for_status()

    data = response.json()

    # Parse the two most common API response shapes.
    if isinstance(data, list) and data:
        # LibreTranslate style: [{"language": "hi", "confidence": 0.95}, ...]
        best = max(data, key=lambda d: d.get("confidence", 0.0))
        lang_code: str = best.get("language", "")
        confidence: float = float(best.get("confidence", 0.0))
    elif isinstance(data, dict):
        # Google Translate V2 / alternative shape:
        # {"data": {"detections": [[{"language": "hi", "confidence": 0.95}]]}}
        detections = data.get("data", {}).get("detections", [[]])
        if detections and detections[0]:
            best = detections[0][0]
            lang_code = best.get("language", "")
            confidence = float(best.get("confidence", 0.0))
        else:
            # Flat dict: {"language": "hi", "confidence": 0.95}
            lang_code = data.get("language", "")
            confidence = float(data.get("confidence", 0.0))
    else:
        lang_code = ""
        confidence = 0.0

    return DetectionResult(language_code=lang_code, confidence=confidence)


def _translate_api(text: str, source_lang: str, target_lang: str) -> str:
    """Perform the actual HTTP request to the translation endpoint.

    Expected request body (LibreTranslate / Google Translate V2 style):
    ::

        {"q": "...", "source": "hi", "target": "en", "api_key": "..."}

    Expected response JSON:
    ::

        {"translatedText": "..."}

    or::

        {"data": {"translations": [{"translatedText": "..."}]}}
    """
    url = f"{config.TRANSLATION_API_ENDPOINT.rstrip('/')}/translate"
    headers = {"Content-Type": "application/json"}
    payload: dict[str, Any] = {
        "q": text,
        "source": source_lang,
        "target": target_lang,
        "api_key": config.TRANSLATION_API_KEY,
    }

    response = requests.post(url, json=payload, headers=headers, timeout=_TRANSLATION_TIMEOUT_SECONDS)
    response.raise_for_status()

    data = response.json()

    # LibreTranslate shape: {"translatedText": "..."}
    if "translatedText" in data:
        return str(data["translatedText"])

    # Google Translate V2 shape:
    # {"data": {"translations": [{"translatedText": "..."}]}}
    translations = data.get("data", {}).get("translations", [])
    if translations:
        return str(translations[0].get("translatedText", text))

    # Fallback — return original text if the response shape is unrecognised.
    return text


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------


def get_session_language(session_state: dict) -> str:
    """Return the BCP-47 code from session_state, defaulting to 'en'.

    Args:
        session_state: A dict-like object (st.session_state or plain dict).

    Returns:
        The language code if present, non-None, non-empty, and in
        SUPPORTED_LANGUAGE_CODES; 'en' otherwise.  Never raises.
    """
    try:
        code = session_state.get("session_language_code")
        if code and isinstance(code, str) and code in SUPPORTED_LANGUAGE_CODES:
            return code
    except Exception:
        pass
    return "en"


def get_ui_label(lang_code: str, key: str) -> str:
    """Return the UI label for key in lang_code, with double fallback.

    Fallback chain:
      1. LOCALIZATION[lang_code][key]   — happy path
      2. LOCALIZATION["en"][key]        — unknown lang_code or missing key
      3. ""                             — key absent from English entry too

    Args:
        lang_code: BCP-47 code (e.g. "hi").
        key:       One of the 12 required UI string keys.

    Returns:
        The native-script string, English fallback, or empty string.
        Never raises.
    """
    try:
        return LOCALIZATION[lang_code][key]
    except (KeyError, TypeError):
        pass
    try:
        return LOCALIZATION["en"][key]
    except (KeyError, TypeError):
        pass
    return ""


def detect_language(text: str) -> DetectionResult:
    """Detect the language of *text* using the configured translation API.

    The API call is enforced to complete within 3 seconds.

    Args:
        text: Arbitrary free-text input from the farmer (any language).

    Returns:
        A :class:`DetectionResult` with ``language_code`` and ``confidence``.

    Raises:
        UndetectableLanguageError: If the detected confidence is below 0.80.
        UnsupportedLanguageError:  If the detected language code is not in
                                   :data:`SUPPORTED_LANGUAGE_CODES`.
        TranslationTimeoutError:   If the API does not respond within 3 seconds.
    """
    result: DetectionResult = _call_with_timeout(
        _detect_language_api,
        _DETECTION_TIMEOUT_SECONDS,
        text,
    )

    # Req 1.3 — confidence gate
    if result.confidence < _MIN_CONFIDENCE:
        raise UndetectableLanguageError(
            f"Language detection confidence {result.confidence:.4f} is below the "
            f"required threshold of {_MIN_CONFIDENCE}. "
            f"Raw detected code: '{result.language_code}'."
        )

    # Req 1.4 — supported language gate
    if result.language_code not in SUPPORTED_LANGUAGE_CODES:
        raise UnsupportedLanguageError(
            f"Detected language '{result.language_code}' is not in the set of "
            f"supported languages: {sorted(SUPPORTED_LANGUAGE_CODES)}."
        )

    return result


def translate_to_english(text: str, source_lang: str) -> str:
    """Translate *text* from *source_lang* to English.

    The API call is enforced to complete within 5 seconds.

    Args:
        text:        The farmer's message in their native language.
        source_lang: BCP-47 code of the source language (e.g. ``"hi"``).

    Returns:
        The English translation of *text*.  Returns *text* unchanged if
        *source_lang* is already ``"en"`` (avoids a redundant API round-trip).

    Raises:
        TranslationTimeoutError: If the API does not respond within 5 seconds.
    """
    if source_lang == "en":
        return text

    if not TRANSLATION_API_AVAILABLE:
        return text

    try:
        return _call_with_timeout(
            _translate_api,
            _TRANSLATION_TIMEOUT_SECONDS,
            text,
            source_lang,
            "en",
        )
    except TranslationTimeoutError:
        raise
    except requests.HTTPError as e:
        logger.warning("Translation API returned %s", e.response.status_code)
        return text
    except (ConnectionError, OSError) as e:
        logger.warning("Translation API unreachable: %s", type(e).__name__)
        return text


def translate_from_english(text: str, target_lang: str) -> str:
    """Translate English *text* to *target_lang*.

    The API call is enforced to complete within 5 seconds.

    Args:
        text:        The IPM engine's English response.
        target_lang: BCP-47 code of the farmer's language (e.g. ``"ta"``).

    Returns:
        The translated text in *target_lang*.  Returns *text* unchanged if
        *target_lang* is ``"en"`` (avoids a redundant API round-trip).

    Raises:
        TranslationTimeoutError: If the API does not respond within 5 seconds.
    """
    if target_lang == "en":
        return text

    if not TRANSLATION_API_AVAILABLE:
        return text

    try:
        return _call_with_timeout(
            _translate_api,
            _TRANSLATION_TIMEOUT_SECONDS,
            text,
            "en",
            target_lang,
        )
    except TranslationTimeoutError:
        raise
    except requests.HTTPError as e:
        logger.warning("Translation API returned %s", e.response.status_code)
        return text
    except (ConnectionError, OSError) as e:
        logger.warning("Translation API unreachable: %s", type(e).__name__)
        return text


def get_or_detect_session_language(text: str, session_state: dict) -> str:
    """Return the session's language code, detecting it on the first call.

    On the *first* message in a session (``session_state`` does not yet
    contain :data:`SESSION_LANGUAGE_KEY`), this function calls
    :func:`detect_language` and stores the resulting code in
    ``session_state[SESSION_LANGUAGE_KEY]``.

    On all *subsequent* messages the stored code is returned directly without
    calling the detection API again (Req 1.7).

    Args:
        text:          The farmer's message text.
        session_state: A ``dict``-like Streamlit ``session_state`` (or any
                       plain ``dict`` during testing).

    Returns:
        The BCP-47 language code for this session (e.g. ``"hi"``).

    Raises:
        UndetectableLanguageError: Propagated from :func:`detect_language`.
        UnsupportedLanguageError:  Propagated from :func:`detect_language`.
        TranslationTimeoutError:   Propagated from :func:`detect_language`.
    """
    existing = session_state.get(SESSION_LANGUAGE_KEY)
    if existing:
        return existing

    result = detect_language(text)
    session_state[SESSION_LANGUAGE_KEY] = result.language_code
    return result.language_code
