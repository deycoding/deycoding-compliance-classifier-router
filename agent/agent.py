"""Compliance Classification Agent - Proxy to Encoder Classifier
Receives prompts, classifies via encoder model, returns routing decision.
Exposes stable API for any upstream service (router agent, chatbot, monitoring).
"""
import time
from collections import defaultdict
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field
import httpx

from config import (
    CLASSIFIER_URL,
    CLASSIFIER_TIMEOUT,
    CONFIDENCE_THRESHOLD,
    FALLBACK_LABEL,
    AGENT_PORT,
)

app = FastAPI(
    title="Compliance Classification Agent",
    version="1.0",
    description="Classifies queries for PII and complexity routing",
)

# === REQUEST / RESPONSE MODELS ===

class ClassifyRequest(BaseModel):
    prompt: str = Field(..., min_length=1, max_length=5000)
    request_id: str = Field(default="", description="Optional tracking ID from caller")

class ClassifyResponse(BaseModel):
    prompt: str
    label: str
    confidence: float
    probabilities: dict
    request_id: str
    metrics: dict

# === METRICS ===

class AgentMetrics:
    def __init__(self):
        self.total_requests = 0
        self.label_counts = defaultdict(int)
        self.fallback_count = 0
        self.classifier_errors = 0
        self.latencies = []
        self.start_time = time.time()

    def record_success(self, label, latency):
        self.total_requests += 1
        self.label_counts[label] += 1
        self.latencies.append(latency)
        if len(self.latencies) > 10000:
            self.latencies = self.latencies[-5000:]

    def record_fallback(self):
        self.total_requests += 1
        self.fallback_count += 1

    def record_error(self):
        self.total_requests += 1
        self.classifier_errors += 1

    def summary(self):
        s = sorted(self.latencies) if self.latencies else [0]
        uptime = time.time() - self.start_time
        return {
            "total_requests": self.total_requests,
            "classifier_errors": self.classifier_errors,
            "fallback_count": self.fallback_count,
            "uptime_seconds": round(uptime, 0),
            "label_distribution": dict(self.label_counts),
            "latency": {
                "p50_ms": round(s[len(s)//2], 2) if s else 0,
                "p95_ms": round(s[int(len(s)*0.95)], 2) if s else 0,
                "p99_ms": round(s[int(len(s)*0.99)], 2) if s else 0,
                "mean_ms": round(sum(s)/len(s), 2) if s else 0,
            },
        }

metrics = AgentMetrics()

# === ENDPOINTS ===

@app.post("/classify", response_model=ClassifyResponse)
async def classify(req: ClassifyRequest):
    """Classify a prompt - calls encoder model, returns label + confidence."""
    start = time.time()

    # Validate
    prompt = req.prompt.strip()
    if not prompt:
        raise HTTPException(status_code=400, detail="Prompt cannot be empty")

    # Call classifier
    try:
        async with httpx.AsyncClient(verify=False, timeout=CLASSIFIER_TIMEOUT) as client:
            resp = await client.post(
                f"{CLASSIFIER_URL}/route",
                json={"query": prompt}
            )
            resp.raise_for_status()
            result = resp.json()
    except httpx.TimeoutException:
        metrics.record_error()
        return ClassifyResponse(
            prompt=prompt,
            label=FALLBACK_LABEL,
            confidence=0.0,
            probabilities={},
            request_id=req.request_id,
            metrics={"error": "classifier_timeout", "fallback": True, "latency_ms": round((time.time()-start)*1000, 2)},
        )
    except Exception as e:
        metrics.record_error()
        return ClassifyResponse(
            prompt=prompt,
            label=FALLBACK_LABEL,
            confidence=0.0,
            probabilities={},
            request_id=req.request_id,
            metrics={"error": str(e), "fallback": True, "latency_ms": round((time.time()-start)*1000, 2)},
        )

    # Extract results
    label = result.get("label", FALLBACK_LABEL)
    confidence = result.get("confidence", 0.0)
    probabilities = result.get("probabilities", {})

    # Confidence check - if too low, use fallback (safest route)
    if confidence < CONFIDENCE_THRESHOLD:
        metrics.record_fallback()
        label = FALLBACK_LABEL

    latency = (time.time() - start) * 1000
    metrics.record_success(label, latency)

    return ClassifyResponse(
        prompt=prompt,
        label=label,
        confidence=confidence,
        probabilities=probabilities,
        request_id=req.request_id,
        metrics={
            "latency_ms": round(latency, 2),
            "classifier_latency_ms": result.get("latency_ms", 0),
            "token_count": result.get("token_count", 0),
            "fallback": confidence < CONFIDENCE_THRESHOLD,
        },
    )

@app.get("/health")
async def health():
    """Health check - verifies agent is running and classifier is reachable."""
    classifier_healthy = False
    try:
        async with httpx.AsyncClient(verify=False, timeout=5) as client:
            resp = await client.get(f"{CLASSIFIER_URL}/health")
            classifier_healthy = resp.status_code == 200
    except Exception:
        pass

    return {
        "status": "healthy" if classifier_healthy else "degraded",
        "agent": "running",
        "classifier_reachable": classifier_healthy,
        "classifier_url": CLASSIFIER_URL,
        "confidence_threshold": CONFIDENCE_THRESHOLD,
        "fallback_label": FALLBACK_LABEL,
    }

@app.get("/metrics")
async def get_metrics():
    """Agent-level metrics - routing stats, latency, errors."""
    return metrics.summary()
