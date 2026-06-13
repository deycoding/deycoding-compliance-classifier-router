"""Compliance Router Agent - Receives user prompt, classifies, routes to LLM.
Calls classification agent for label, then forwards to appropriate LLM endpoint.
"""
import time, uuid
from collections import defaultdict
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field
import httpx

from config import AGENT_URL, LLM_ENDPOINTS, AGENT_TIMEOUT, LLM_TIMEOUT

app = FastAPI(
    title="Compliance Router Agent",
    version="1.0",
    description="Routes user queries to appropriate LLM based on classification",
)

# === REQUEST / RESPONSE MODELS ===

class ChatRequest(BaseModel):
    prompt: str = Field(..., min_length=1, max_length=5000)
    user_id: str = Field(default="", description="Optional user identifier")

class ChatResponse(BaseModel):
    answer: str | None
    prompt: str
    routing: dict
    metadata: dict

# === METRICS ===

class RouterMetrics:
    def __init__(self):
        self.total_requests = 0
        self.label_counts = defaultdict(int)
        self.llm_calls = 0
        self.llm_errors = 0
        self.agent_errors = 0
        self.no_endpoint_count = 0
        self.latencies = []
        self.start_time = time.time()

    def record(self, label, latency):
        self.total_requests += 1
        self.label_counts[label] += 1
        self.latencies.append(latency)
        if len(self.latencies) > 10000:
            self.latencies = self.latencies[-5000:]

    def summary(self):
        s = sorted(self.latencies) if self.latencies else [0]
        return {
            "total_requests": self.total_requests,
            "llm_calls": self.llm_calls,
            "llm_errors": self.llm_errors,
            "agent_errors": self.agent_errors,
            "no_endpoint_count": self.no_endpoint_count,
            "uptime_seconds": round(time.time() - self.start_time, 0),
            "label_distribution": dict(self.label_counts),
            "latency": {
                "p50_ms": round(s[len(s)//2], 2) if s else 0,
                "p95_ms": round(s[int(len(s)*0.95)], 2) if s else 0,
                "mean_ms": round(sum(s)/len(s), 2) if s else 0,
            },
        }

metrics = RouterMetrics()

# === ENDPOINTS ===

@app.post("/chat", response_model=ChatResponse)
async def chat(req: ChatRequest):
    """Receive prompt, classify, route to LLM, return answer."""
    start = time.time()
    request_id = str(uuid.uuid4())[:8]

    prompt = req.prompt.strip()
    if not prompt:
        raise HTTPException(status_code=400, detail="Prompt cannot be empty")

    # Step 1: Call classification agent
    classification = None
    try:
        async with httpx.AsyncClient(verify=False, timeout=AGENT_TIMEOUT) as client:
            resp = await client.post(
                f"{AGENT_URL}/classify",
                json={"prompt": prompt, "request_id": request_id}
            )
            resp.raise_for_status()
            classification = resp.json()
    except Exception as e:
        metrics.agent_errors += 1
        metrics.total_requests += 1
        return ChatResponse(
            answer=None,
            prompt=prompt,
            routing={"error": f"Classification agent unreachable: {str(e)}"},
            metadata={"request_id": request_id, "latency_ms": round((time.time()-start)*1000, 2)},
        )

    label = classification.get("label", "complex_pii")
    confidence = classification.get("confidence", 0.0)
    classifier_latency = classification.get("metrics", {}).get("latency_ms", 0)

    # Step 2: Look up LLM endpoint
    llm_url = LLM_ENDPOINTS.get(label, "")

    # Step 3: If no LLM configured, return classification only
    if not llm_url:
        metrics.no_endpoint_count += 1
        total_latency = (time.time() - start) * 1000
        metrics.record(label, total_latency)
        return ChatResponse(
            answer=None,
            prompt=prompt,
            routing={
                "label": label,
                "confidence": confidence,
                "llm_endpoint": "not_configured",
                "message": f"No LLM endpoint configured for label: {label}",
            },
            metadata={
                "request_id": request_id,
                "classifier_latency_ms": classifier_latency,
                "total_latency_ms": round(total_latency, 2),
            },
        )

    # Step 4: Call LLM
    llm_response = None
    llm_latency = 0
    try:
        llm_start = time.time()
        async with httpx.AsyncClient(verify=False, timeout=LLM_TIMEOUT) as client:
            resp = await client.post(
                llm_url,
                json={"prompt": prompt}
            )
            resp.raise_for_status()
            llm_response = resp.json()
        llm_latency = (time.time() - llm_start) * 1000
        metrics.llm_calls += 1
    except httpx.TimeoutException:
        metrics.llm_errors += 1
        llm_response = {"error": "LLM timeout"}
    except Exception as e:
        metrics.llm_errors += 1
        llm_response = {"error": str(e)}

    # Step 5: Return combined response
    total_latency = (time.time() - start) * 1000
    metrics.record(label, total_latency)

    answer = llm_response.get("response", llm_response.get("answer", llm_response.get("error")))

    return ChatResponse(
        answer=answer,
        prompt=prompt,
        routing={
            "label": label,
            "confidence": confidence,
            "llm_endpoint": llm_url,
            "data_residency": "in-country" if "pii" in label else "cross-region-allowed",
            "model_tier": "small" if "simple" in label else "large",
        },
        metadata={
            "request_id": request_id,
            "classifier_latency_ms": classifier_latency,
            "llm_latency_ms": round(llm_latency, 2),
            "total_latency_ms": round(total_latency, 2),
        },
    )

@app.get("/health")
async def health():
    """Health check - verifies router and agent connectivity."""
    agent_healthy = False
    try:
        async with httpx.AsyncClient(verify=False, timeout=5) as client:
            resp = await client.get(f"{AGENT_URL}/health")
            agent_healthy = resp.status_code == 200
    except Exception:
        pass

    llm_configured = {k: bool(v) for k, v in LLM_ENDPOINTS.items()}

    return {
        "status": "healthy" if agent_healthy else "degraded",
        "router": "running",
        "agent_reachable": agent_healthy,
        "agent_url": AGENT_URL,
        "llm_endpoints_configured": llm_configured,
    }

@app.get("/metrics")
async def get_metrics():
    """Router metrics - routing stats, LLM call counts, latency."""
    return metrics.summary()
