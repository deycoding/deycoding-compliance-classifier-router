"""Router configuration - all values from environment variables."""
import os

# Classification agent endpoint
AGENT_URL = os.environ.get("AGENT_URL", "https://localhost:8001")

# LLM endpoints per routing label
LLM_ENDPOINTS = {
    "simple_no_pii": os.environ.get("LLM_SMALL_CRIS", ""),
    "simple_pii": os.environ.get("LLM_SMALL_LOCAL", ""),
    "complex_no_pii": os.environ.get("LLM_LARGE_CRIS", ""),
    "complex_pii": os.environ.get("LLM_LARGE_LOCAL", ""),
}

# Timeouts
AGENT_TIMEOUT = int(os.environ.get("AGENT_TIMEOUT", "10"))
LLM_TIMEOUT = int(os.environ.get("LLM_TIMEOUT", "30"))

# Router settings
ROUTER_PORT = int(os.environ.get("ROUTER_PORT", "8002"))
