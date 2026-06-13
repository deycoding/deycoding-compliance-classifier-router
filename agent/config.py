"""Externalized configuration - all values from environment variables.
Change routing by updating ECS task definition env vars. No code rebuild needed.
"""
import os

# Classifier endpoint (BERT encoder service)
CLASSIFIER_URL = os.environ.get("CLASSIFIER_URL", "https://localhost:8000")

# LLM endpoints per routing label
LLM_ENDPOINTS = {
    "simple_no_pii": os.environ.get("LLM_SMALL_CRIS", ""),
    "simple_pii": os.environ.get("LLM_SMALL_LOCAL", ""),
    "complex_no_pii": os.environ.get("LLM_LARGE_CRIS", ""),
    "complex_pii": os.environ.get("LLM_LARGE_LOCAL", ""),
}

# Agent settings
AGENT_PORT = int(os.environ.get("AGENT_PORT", "8001"))
CLASSIFIER_TIMEOUT = int(os.environ.get("CLASSIFIER_TIMEOUT", "5"))
LLM_TIMEOUT = int(os.environ.get("LLM_TIMEOUT", "30"))
CONFIDENCE_THRESHOLD = float(os.environ.get("CONFIDENCE_THRESHOLD", "70.0"))
FALLBACK_LABEL = os.environ.get("FALLBACK_LABEL", "complex_pii")
