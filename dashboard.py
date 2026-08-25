"""Streamlit admin dashboard for the agri-ipm-chatbot.

Run with:
    streamlit run dashboard.py

Displays disease/remedy trends, language breakdown, and summary statistics
for remedy confirmations stored in the local SQLite database.
"""

from __future__ import annotations

from datetime import date, timedelta
from collections import defaultdict

import streamlit as st

import config  # triggers fail-fast env validation at import time
from db import DatabaseAccessor, DBTimeoutError


# ---------------------------------------------------------------------------
# Module-level DB accessor (initialised once per Streamlit process)
# ---------------------------------------------------------------------------

_db: DatabaseAccessor = DatabaseAccessor(config.DB_PATH)
_db.ensure_schema()


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _iso(d: date) -> str:
    """Return ISO date string 'YYYY-MM-DD' from a datetime.date object."""
    return d.isoformat()


def _init_session_state() -> None:
    """Ensure all required session_state keys exist with safe defaults."""
    defaults: dict = {
        "dashboard_loading": False,
        "cached_confirmations": None,
        "cached_language_breakdown": None,
        "cached_summary_stats": None,
        "dashboard_date_range": None,
    }
    for key, value in defaults.items():
        if key not in st.session_state:
            st.session_state[key] = value


# ---------------------------------------------------------------------------
# Pivot helper for remedy trend chart
# ---------------------------------------------------------------------------

def _pivot_confirmations(records: list[dict]) -> dict[str, dict[str, int]]:
    """
    Pivot a list of confirmation dicts into a nested mapping suitable for
    building a DataFrame:
        { date_str -> { remedy -> count } }
    """
    pivot: dict[str, dict[str, int]] = defaultdict(lambda: defaultdict(int))
    for row in records:
        # timestamp_utc is like "2025-01-15T10:23:45Z" — take the date part
        day = row["timestamp_utc"][:10]
        remedy = row["remedy"]
        pivot[day][remedy] += 1
    return pivot


def _build_trend_data(records: list[dict]) -> dict | None:
    """
    Build a dict-of-lists mapping (keyed by column name) from confirmation
    records for use with st.line_chart.  Returns None if records is empty.
    """
    if not records:
        return None

    pivot = _pivot_confirmations(records)
    all_dates = sorted(pivot.keys())
    all_remedies: list[str] = sorted(
        {remedy for day_data in pivot.values() for remedy in day_data}
    )

    data: dict[str, list] = {"date": all_dates}
    for remedy in all_remedies:
        data[remedy] = [pivot[day].get(remedy, 0) for day in all_dates]

    return data


# ---------------------------------------------------------------------------
# Main dashboard
# ---------------------------------------------------------------------------

def main() -> None:
    st.set_page_config(
        page_title="Agri-IPM Admin Dashboard",
        page_icon="🌾",
        layout="wide",
    )
    st.title("🌾 Agri-IPM Admin Dashboard")

    _init_session_state()

    # ------------------------------------------------------------------
    # Sidebar — date range picker
    # ------------------------------------------------------------------
    today = date.today()
    min_date = today - timedelta(days=365)
    default_start = today - timedelta(days=30)

    st.sidebar.header("Date Range")

    start_date: date = st.sidebar.date_input(
        "Start date",
        value=default_start,
        min_value=min_date,
        max_value=today,
    )
    end_date: date = st.sidebar.date_input(
        "End date",
        value=today,
        min_value=min_date,
        max_value=today,
    )

    # Enforce minimum span of 1 day
    if end_date < start_date:
        st.sidebar.error("End date must not be before start date.")
        end_date = start_date

    if (end_date - start_date).days < 1:
        st.sidebar.warning(
            "Minimum selectable span is 1 day. End date adjusted forward by 1 day."
        )
        end_date = start_date + timedelta(days=1)
        if end_date > today:
            end_date = today
            start_date = today - timedelta(days=1)

    date_range_key = (_iso(start_date), _iso(end_date))

    # ------------------------------------------------------------------
    # Concurrent query guard + data fetching
    # ------------------------------------------------------------------
    if not st.session_state["dashboard_loading"]:
        st.session_state["dashboard_loading"] = True
        try:
            with st.spinner("Loading data..."):
                timed_out = False

                # --- confirmations ---
                try:
                    confirmations = _db.query_confirmations(
                        _iso(start_date), _iso(end_date)
                    )
                    st.session_state["cached_confirmations"] = confirmations
                except DBTimeoutError:
                    timed_out = True
                    confirmations = st.session_state["cached_confirmations"] or []

                # --- language breakdown ---
                try:
                    language_breakdown = _db.query_language_breakdown(
                        _iso(start_date), _iso(end_date)
                    )
                    st.session_state["cached_language_breakdown"] = language_breakdown
                except DBTimeoutError:
                    timed_out = True
                    language_breakdown = (
                        st.session_state["cached_language_breakdown"] or []
                    )

                # --- summary stats ---
                try:
                    summary_stats = _db.query_summary_stats(
                        _iso(start_date), _iso(end_date)
                    )
                    st.session_state["cached_summary_stats"] = summary_stats
                except DBTimeoutError:
                    timed_out = True
                    summary_stats = st.session_state["cached_summary_stats"] or {
                        "unique_sessions": 0,
                        "total_confirmations": 0,
                    }

                if timed_out:
                    st.error(
                        "Data retrieval failed. Showing previous data if available."
                    )

                st.session_state["dashboard_date_range"] = date_range_key

        finally:
            st.session_state["dashboard_loading"] = False

    else:
        # Another query is already in progress — use cached values
        confirmations = st.session_state["cached_confirmations"] or []
        language_breakdown = st.session_state["cached_language_breakdown"] or []
        summary_stats = st.session_state["cached_summary_stats"] or {
            "unique_sessions": 0,
            "total_confirmations": 0,
        }

    # ------------------------------------------------------------------
    # Section 1 — Disease / Remedy Trend
    # ------------------------------------------------------------------
    st.header("Disease / Remedy Trend")
    st.caption(
        f"Confirmation counts by remedy per day — "
        f"{_iso(start_date)} to {_iso(end_date)}"
    )

    trend_data = _build_trend_data(confirmations)
    if trend_data is None:
        st.info("No data for the selected date range.")
    else:
        import pandas as pd  # imported lazily to avoid import overhead when empty

        trend_df = pd.DataFrame(trend_data).set_index("date")
        st.line_chart(trend_df)

    st.divider()

    # ------------------------------------------------------------------
    # Section 2 — Language Breakdown
    # ------------------------------------------------------------------
    st.header("Language Breakdown")
    st.caption(
        "Sessions by detected language code — "
        f"{_iso(start_date)} to {_iso(end_date)}"
    )

    if not language_breakdown:
        st.info("No data for the selected date range.")
    else:
        import pandas as pd

        lang_df = pd.DataFrame(language_breakdown)
        # Ensure consistent column order for display
        display_cols = [c for c in ("language_code", "count", "percentage") if c in lang_df.columns]
        lang_df = lang_df[display_cols]

        st.dataframe(lang_df, use_container_width=True, hide_index=True)

        chart_df = lang_df.set_index("language_code")[["count", "percentage"]]
        st.bar_chart(chart_df)

    st.divider()

    # ------------------------------------------------------------------
    # Section 3 — Summary Statistics
    # ------------------------------------------------------------------
    st.header("Summary Statistics")
    st.caption(
        f"Aggregated for {_iso(start_date)} to {_iso(end_date)}"
    )

    unique_sessions = summary_stats.get("unique_sessions", 0)
    total_confirmations = summary_stats.get("total_confirmations", 0)

    if unique_sessions == 0 and total_confirmations == 0:
        st.info("No data for the selected date range.")
    else:
        col1, col2 = st.columns(2)
        with col1:
            st.metric(label="Unique Sessions", value=unique_sessions)
        with col2:
            st.metric(label="Total Confirmations", value=total_confirmations)


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

if __name__ == "__main__":
    main()
