import requests
import logging

logger = logging.getLogger("weather_service")

# Dictionary mapping Open-Meteo WMO numeric codes to descriptive words
WMO_CODE_MAP = {
    0: "Clear Sky",
    1: "Mainly Clear", 2: "Partly Cloudy", 3: "Overcast",
    45: "Foggy", 48: "Depositing Rime Fog",
    51: "Light Drizzle", 53: "Moderate Drizzle", 55: "Dense Drizzle",
    61: "Slight Rain", 63: "Moderate Rain", 65: "Heavy Rain",
    71: "Slight Snow", 73: "Moderate Snow", 75: "Heavy Snow",
    77: "Snow Grains",
    80: "Slight Rain Showers", 81: "Moderate Rain Showers", 82: "Violent Rain Showers",
    85: "Slight Snow Showers", 86: "Heavy Snow Showers",
    95: "Thunderstorm", 96: "Thunderstorm with Slight Hail", 99: "Thunderstorm with Heavy Hail"
}

# Condition strings from WMO_CODE_MAP that indicate spray operations should be delayed.
# The model cross-references this set when composing weather-aware IPM advice.
SPRAY_ADVERSE_CONDITIONS: frozenset[str] = frozenset({
    "Light Drizzle", "Moderate Drizzle", "Dense Drizzle",
    "Slight Rain", "Moderate Rain", "Heavy Rain",
    "Slight Rain Showers", "Moderate Rain Showers", "Violent Rain Showers",
    "Thunderstorm", "Thunderstorm with Slight Hail", "Thunderstorm with Heavy Hail",
    "Slight Snow", "Moderate Snow", "Heavy Snow",
    "Slight Snow Showers", "Heavy Snow Showers",
    "Snow Grains",
})


def get_live_weather(lat: float, lon: float) -> dict:
    """
    Fetches real-time weather metrics from Open-Meteo using dynamic coordinates.
    Maps numeric codes to descriptive strings for clean LLM prompt digestion.
    """
    url = (
        f"https://api.open-meteo.com/v1/forecast"
        f"?latitude={lat}&longitude={lon}&current_weather=true"
    )
    try:
        response = requests.get(url, timeout=4)
        response.raise_for_status()
        data = response.json()
        
        current = data.get("current_weather", {})
        code = current.get("weathercode", 0)
        
        # Look up numeric code to get human-readable text (fallback to 'Unknown')
        condition_text = WMO_CODE_MAP.get(code, "Unknown")
        
        return {
            "temperature": current.get("temperature", "Unknown"),
            "windspeed": current.get("windspeed", "Unknown"),
            "condition": condition_text,
            "status": "success"
        }
    except Exception as e:
        logger.warning(f"Weather tool fetch failed for coordinates ({lat}, {lon}): {str(e)}")
        return {
            "temperature": "Unknown",
            "windspeed": "Unknown",
            "condition": "Unknown",
            "status": "failed"
        }


def format_weather_grounding(region_name: str, weather: dict) -> str:
    """Build the weather system-grounding message content string.

    Returns an empty string when weather fetch failed (status != 'success')
    so the caller can skip appending the weather message entirely.
    """
    if weather.get("status") != "success":
        return ""

    temp = weather.get("temperature", "Unknown")
    wind = weather.get("windspeed", "Unknown")
    condition = weather.get("condition", "Unknown")

    advisory = ""
    if condition in SPRAY_ADVERSE_CONDITIONS:
        advisory = (
            f" SPRAY DELAY ADVISORY: Current conditions ({condition}) are adverse "
            f"for pesticide/fungicide application. Advise the farmer to postpone "
            f"all spray operations until conditions improve."
        )

    return (
        f"Current Field Weather at {region_name}: "
        f"Temp {temp}°C, Wind {wind} km/h, Conditions: {condition}.{advisory}"
    )
