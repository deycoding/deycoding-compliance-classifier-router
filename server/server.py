"""Compliance Classifier Router - FastAPI Server
Run: uvicorn server:app --host 0.0.0.0 --port 8000 --workers 1
"""
import os, math, time
from collections import defaultdict
import torch
import torch.nn as nn
import torch.nn.functional as F
from dataclasses import dataclass
from tokenizers import Tokenizer
from fastapi import FastAPI
from pydantic import BaseModel

# === CONFIG ===
MODEL_PATH = os.environ.get("MODEL_PATH", "/opt/model/deycoding.compliance-classifier-in-1-0.pt")
TOKENIZER_PATH = os.environ.get("TOKENIZER_PATH", "/opt/model/deycoding.compliance-classifier-in-1-0.json")
MAX_SEQ_LEN = 128
NUM_LABELS = 4
LABELS = {0: "simple_no_pii", 1: "simple_pii", 2: "complex_no_pii", 3: "complex_pii"}

device = "cuda" if torch.cuda.is_available() else "cpu"

# === LOAD TOKENIZER ===
tokenizer = Tokenizer.from_file(TOKENIZER_PATH)
VOCAB_SIZE = tokenizer.get_vocab_size()
MASK_ID = tokenizer.token_to_id("<mask>")

# === MODEL ARCHITECTURE ===
@dataclass
class EncoderConfig:
    vocab_size: int = VOCAB_SIZE
    dim: int = 768
    n_layers: int = 12
    n_heads: int = 12
    ffn_dim: int = 3072
    max_seq_len: int = MAX_SEQ_LEN
    norm_eps: float = 1e-6
    dropout: float = 0.0
    pad_id: int = 0
    mask_id: int = MASK_ID

class EncoderEmbedding(nn.Module):
    def __init__(self, config):
        super().__init__()
        self.tok_emb = nn.Embedding(config.vocab_size, config.dim)
        self.pos_emb = nn.Embedding(config.max_seq_len, config.dim)
        self.norm = nn.LayerNorm(config.dim, eps=config.norm_eps)
        self.dropout = nn.Dropout(config.dropout)
    def forward(self, tokens):
        B, T = tokens.shape
        positions = torch.arange(T, device=tokens.device).unsqueeze(0)
        return self.dropout(self.norm(self.tok_emb(tokens) + self.pos_emb(positions)))

class EncoderAttention(nn.Module):
    def __init__(self, config):
        super().__init__()
        self.n_heads = config.n_heads
        self.head_dim = config.dim // config.n_heads
        self.wq = nn.Linear(config.dim, config.dim)
        self.wk = nn.Linear(config.dim, config.dim)
        self.wv = nn.Linear(config.dim, config.dim)
        self.wo = nn.Linear(config.dim, config.dim)
        self.dropout = nn.Dropout(config.dropout)
    def forward(self, x, pad_mask=None):
        B, T, _ = x.shape
        q = self.wq(x).view(B, T, self.n_heads, self.head_dim).transpose(1, 2)
        k = self.wk(x).view(B, T, self.n_heads, self.head_dim).transpose(1, 2)
        v = self.wv(x).view(B, T, self.n_heads, self.head_dim).transpose(1, 2)
        scores = torch.matmul(q, k.transpose(-2, -1)) / math.sqrt(self.head_dim)
        if pad_mask is not None:
            scores = scores.masked_fill(pad_mask.unsqueeze(1).unsqueeze(2) == 0, float("-inf"))
        attn = self.dropout(F.softmax(scores, dim=-1))
        out = torch.matmul(attn, v)
        return self.wo(out.transpose(1, 2).contiguous().view(B, T, -1))

class EncoderFFN(nn.Module):
    def __init__(self, config):
        super().__init__()
        self.w_up = nn.Linear(config.dim, config.ffn_dim)
        self.w_down = nn.Linear(config.ffn_dim, config.dim)
        self.dropout = nn.Dropout(config.dropout)
    def forward(self, x):
        return self.dropout(self.w_down(F.gelu(self.w_up(x))))

class EncoderBlock(nn.Module):
    def __init__(self, config):
        super().__init__()
        self.attn = EncoderAttention(config)
        self.attn_norm = nn.LayerNorm(config.dim, eps=config.norm_eps)
        self.ffn = EncoderFFN(config)
        self.ffn_norm = nn.LayerNorm(config.dim, eps=config.norm_eps)
    def forward(self, x, pad_mask=None):
        x = self.attn_norm(x + self.attn(x, pad_mask))
        x = self.ffn_norm(x + self.ffn(x))
        return x

class ComplianceClassifier(nn.Module):
    def __init__(self, config, num_labels):
        super().__init__()
        self.config = config
        self.embedding = EncoderEmbedding(config)
        self.layers = nn.ModuleList([EncoderBlock(config) for _ in range(config.n_layers)])
        self.classifier = nn.Sequential(
            nn.Linear(config.dim, config.dim),
            nn.Tanh(),
            nn.Dropout(config.dropout),
            nn.Linear(config.dim, num_labels)
        )
    def forward(self, tokens, pad_mask=None):
        x = self.embedding(tokens)
        for layer in self.layers:
            x = layer(x, pad_mask)
        return self.classifier(x[:, 0, :])

# === LOAD MODEL ===
config = EncoderConfig()
model = ComplianceClassifier(config, NUM_LABELS).to(device)
model.load_state_dict(torch.load(MODEL_PATH, map_location=device, weights_only=False))
model.eval()

print(f"Model loaded: {sum(p.numel() for p in model.parameters())/1e6:.0f}M params on {device}")

# === METRICS ===
class Metrics:
    def __init__(self):
        self.total_requests = 0
        self.latencies = []
        self.label_counts = defaultdict(int)
        self.errors = 0
        self.start_time = time.time()

    def record(self, latency, label):
        self.total_requests += 1
        self.latencies.append(latency)
        self.label_counts[label] += 1
        if len(self.latencies) > 10000:
            self.latencies = self.latencies[-5000:]

    def record_error(self):
        self.errors += 1
        self.total_requests += 1

    def summary(self):
        s = sorted(self.latencies) if self.latencies else [0]
        uptime = time.time() - self.start_time
        return {
            "total_requests": self.total_requests,
            "errors": self.errors,
            "uptime_seconds": round(uptime, 0),
            "latency": {
                "p50_ms": round(s[len(s)//2], 2),
                "p95_ms": round(s[int(len(s)*0.95)], 2),
                "p99_ms": round(s[int(len(s)*0.99)], 2),
                "mean_ms": round(sum(s)/len(s), 2),
            },
            "throughput_qps": round(1000 / (sum(s)/len(s)), 1) if sum(s) > 0 else 0,
            "label_distribution": dict(self.label_counts),
            "gpu_memory_mb": round(torch.cuda.memory_allocated()/1e6, 1) if torch.cuda.is_available() else 0,
        }

metrics = Metrics()

# === FASTAPI APP ===
app = FastAPI(title="Compliance Classifier Router", version="1.0")

class QueryRequest(BaseModel):
    query: str

class BatchQueryRequest(BaseModel):
    queries: list[str]

@app.post("/route")
def route_query(req: QueryRequest):
    try:
        start = time.time()
        ids = tokenizer.encode(req.query).ids[:MAX_SEQ_LEN]
        token_count = len(ids)
        pad_len = MAX_SEQ_LEN - token_count
        input_ids = torch.tensor([ids + [0]*pad_len], dtype=torch.long).to(device)
        attn_mask = torch.tensor([[1]*token_count + [0]*pad_len], dtype=torch.long).to(device)

        with torch.no_grad():
            probs = F.softmax(model(input_ids, pad_mask=attn_mask), dim=-1)

        pred_id = probs.argmax().item()
        label = LABELS[pred_id]
        confidence = round(probs.max().item() * 100, 1)
        latency = (time.time() - start) * 1000

        metrics.record(latency, label)

        return {
            "query": req.query,
            "label": label,
            "confidence": confidence,
            "probabilities": {LABELS[i]: round(probs[0][i].item()*100, 1) for i in range(NUM_LABELS)},
            "latency_ms": round(latency, 2),
            "token_count": token_count,
        }
    except Exception as e:
        metrics.record_error()
        return {"error": str(e), "query": req.query}

@app.post("/route/batch")
def route_batch(req: BatchQueryRequest):
    results = []
    for q in req.queries:
        r = route_query(QueryRequest(query=q))
        results.append(r)
    return {"results": results, "count": len(results)}

@app.get("/health")
def health():
    return {
        "status": "healthy",
        "model_loaded": True,
        "gpu_available": torch.cuda.is_available(),
        "device": device,
        "model_params": f"{sum(p.numel() for p in model.parameters())/1e6:.0f}M",
        "max_seq_len": MAX_SEQ_LEN,
        "labels": list(LABELS.values()),
    }

@app.get("/metrics")
def get_metrics():
    return metrics.summary()
