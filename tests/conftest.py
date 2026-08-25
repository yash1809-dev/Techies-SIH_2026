"""Pytest configuration for the agri-ipm-chatbot test suite.

Registers the Hypothesis 'ci' profile used by all property-based tests.
"""

from hypothesis import HealthCheck, settings

settings.register_profile(
    "ci",
    max_examples=100,
    suppress_health_check=[HealthCheck.too_slow],
    deadline=5000,
)
settings.load_profile("ci")
