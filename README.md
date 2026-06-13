# Compliance Classifier Router

A production-ready, end-to-end query classification and routing system for regulated industries. Built from scratch using a ~140M parameter bidirectional transformer encoder, this system classifies incoming queries based on complexity and PII (Personally Identifiable Information) sensitivity, then routes them to the appropriate LLM tier while enforcing data residency compliance. Designed for Financial Services (FSI), Healthcare, and Legal domains where certain data must never leave local infrastructure.

The system consists of three microservices - a GPU-accelerated classifier, a classification proxy agent, and a routing agent - deployed as Docker containers on AWS ECS with CloudFormation-based infrastructure as code. One command deploys the entire stack to any AWS account and region.

## Why This Exists

In regulated industries, sending all queries to a single large language model is both expensive and not optimized. A simple "What is KYC?" query does not need a 70B model, and a query containing a customer's PAN number must not leave the country. This system solves both problems simultaneously by classifying every query before it reaches any LLM, achieving 65-73% cost savings while enforcing data residency at the architectural level - something impossible with Mixture-of-Experts (MoE) approaches.

## Classification Labels

The model classifies every incoming query into one of four routing categories:

| Label | Complexity | PII Present | Routing Action |
|-------|-----------|-------------|----------------|
| `simple_no_pii` | Low | No | Small model, cross-region allowed (cheapest) |
| `simple_pii` | Low | Yes | Small model, local infrastructure only |
| `complex_no_pii` | High | No | Large model, cross-region allowed |
| `complex_pii` | High | Yes | Large model, local infrastructure only (most restrictive) |

## Key Performance Metrics

| Metric | Value |
|--------|-------|
| Classification Accuracy | 99.2% |
| PII Recall | ~100% (conservative - prefers false positive over missed PII) |
| Classification Latency | ~7ms (GPU) / ~72ms (CPU) |
| Throughput | ~130 queries/sec per GPU instance |
| Model Parameters | ~140M |
| Model Size on Disk | ~441 MB |
| GPU Memory Required | ~530 MB (fits on any GPU) |
| PII Types Detected | 14 |
| Languages Supported | English + Hinglish (Hindi-English code-mixed) |

## Architecture

The system is composed of three independently deployable services that communicate over HTTPS within a private VPC. The classifier runs on GPU for sub-10ms inference, while the agent and router run on inexpensive CPU instances since they only perform HTTP routing logic.

```
End User / Chat Application
       |
       v  HTTPS :443  (path: /chat)
+----------------------------------------------+
|          SERVICE ALB (shared)                 |
|  /classify* --> Agent Target Group            |
|  /*         --> Router Target Group (default) |
+----------------------------------------------+
       |                        |
       v  port 8002             v  port 8001
+------------------+    +------------------+
| ROUTER SERVICE   |    | AGENT SERVICE    |
| (ECS, CPU)       |    | (ECS, CPU)       |
| t3.medium        |    | t3.medium        |
|                  |    |                  |
| - Receives /chat |    | - Receives       |
| - Calls agent    |    |   /classify      |
|   /classify      |    | - Calls          |
| - Routes to LLM  |    |   classifier     |
| - Returns answer |    | - Returns label  |
+------------------+    +------------------+
                               |
                               v  HTTPS :443 (internal)
                        +------------------+
                        | CLASSIFIER ALB   |
                        | (internal only)  |
                        +------------------+
                               |
                               v  port 8000
                        +------------------+
                        | CLASSIFIER       |
                        | (ECS, GPU)       |
                        | g4dn.xlarge      |
                        |                  |
                        | ~140M params     |
                        | ~7ms inference   |
                        +------------------+
```

## Services Explained

### 1. Classifier Service (`server/`)

The core ML model. A ~140M parameter bidirectional transformer encoder trained from scratch on 2B tokens of English Wikipedia, then fine-tuned on 50K synthetic FSI examples. Runs on GPU for sub-10ms inference. Exposes a simple REST API that accepts a text query and returns classification probabilities.

- **Runtime:** GPU (g4dn.xlarge recommended)
- **Port:** 8000
- **Endpoints:** POST /route, POST /route/batch, GET /health, GET /metrics
- **Image:** nvidia/cuda base + PyTorch + FastAPI (~4.5 GB)
- **Scaling:** 1 instance handles ~130 QPS, add more behind ALB for higher throughput

### 2. Agent Service (`agent/`)

A lightweight classification proxy that provides a stable API for any upstream service. Receives prompts, validates them, calls the classifier, applies confidence thresholds, and returns structured classification results. If the classifier is unreachable or confidence is below threshold, it falls back to the safest routing label (complex_pii).

- **Runtime:** CPU (t3.medium, no GPU needed)
- **Port:** 8001
- **Endpoints:** POST /classify, GET /health, GET /metrics
- **Image:** python-slim + FastAPI + httpx (~200 MB)
- **Purpose:** Decouples upstream services from direct classifier dependency

### 3. Router Service (`router/`)

The client-facing service that orchestrates the full flow. Receives chat requests from end users, calls the agent for classification, looks up the appropriate LLM endpoint based on the label, forwards the prompt to the selected LLM, and returns the combined response (answer + routing metadata). All LLM endpoints are externalized as environment variables - change routing without rebuilding the image.

- **Runtime:** CPU (t3.medium, no GPU needed)
- **Port:** 8002
- **Endpoints:** POST /chat, GET /health, GET /metrics
- **Image:** python-slim + FastAPI + httpx (~200 MB)
- **Purpose:** End-to-end query routing with full audit trail

## Project Structure

```
compliance-classifier-router/
|
+-- server/                         Classifier Service (GPU)
|   +-- Dockerfile                  nvidia/cuda:12.2 + PyTorch + FastAPI
|   +-- server.py                   FastAPI app: /route, /route/batch, /health, /metrics
|   +-- requirements.txt            torch, fastapi, uvicorn, tokenizers
|   +-- download-model.sh           Downloads model weights from HuggingFace
|
+-- agent/                          Classification Agent (CPU)
|   +-- Dockerfile                  python:3.10-slim + FastAPI + httpx
|   +-- agent.py                    FastAPI app: /classify, /health, /metrics
|   +-- config.py                   Env vars: CLASSIFIER_URL, timeouts, thresholds
|   +-- requirements.txt            fastapi, uvicorn, httpx
|
+-- router/                         Router Agent (CPU)
|   +-- Dockerfile                  python:3.10-slim + FastAPI + httpx
|   +-- router.py                   FastAPI app: /chat, /health, /metrics
|   +-- config.py                   Env vars: AGENT_URL, LLM endpoints
|   +-- requirements.txt            fastapi, uvicorn, httpx
|
+-- cloudformation-cert/            Infrastructure as Code
|   +-- generate-cert.sh            Generate self-signed cert + import to ACM
|   +-- stack-1-server.yaml         VPC + networking + ALB + ECS cluster (classifier)
|   +-- stack-2-agent.yaml          Agent + Router ECS services (shared ALB, path routing)
|
+-- .gitignore                      Prevents model weights, certs, cache from commit
+-- LICENSE                         CC-BY-NC-4.0
+-- deploy.sh                       One-command deployment (9 steps, any region)
+-- README.md                       This file
```

## Model Capabilities

The classification model is hosted on HuggingFace at [deycoding/deycoding-compliance-classifier-router](https://huggingface.co/deycoding/deycoding-compliance-classifier-router) and detects 14 types of Indian PII in both structured and unstructured (human-typed) formats:

| PII Type | Structured Example | Unstructured Example |
|----------|-------------------|---------------------|
| PAN | ABCDE1234F | pan abcde1234f, my pan is ABCDE 1234F |
| Aadhaar | 1234 5678 9012 | aadhar no 123456789012 |
| Phone | +91-98765-43210 | my number is 9876543210, mobile 98765 43210 |
| Email | name@gmail.com | name at gmail dot com |
| UPI | name@oksbi | my upi is 9876543210@paytm |
| Bank Account | 1234-5678-9012 | a/c 12345678, acct no. 1234567890 |
| Credit Card | XXXX-XXXX-XXXX-1234 | card ending 1234, last 4 digits 5678 |
| Date of Birth | 15/03/1990 | born on 15 march 1990, dob 15-03-90 |
| Driving License | MH-0120190012345 | dl number mh01 2019 0012345 |
| Passport | J1234567 | passport J1234567 |
| Voter ID | ABC1234567 | voter id ABC1234567 |
| Address | Flat 4B, Tower 2, Koramangala | flat 4b tower 2 koramangala bangalore 560034 |
| IFSC | SBIN0123456 | ifsc SBIN0123456 |
| Name (contextual) | Amit Patel | amit patel ka balance |

The model handles Hinglish (Hindi-English code-mixed) queries natively - 15% of training data was in Hinglish format, reflecting real usage patterns in Indian financial services.

## Model Architecture

| Property | Value |
|----------|-------|
| Type | Bidirectional Transformer Encoder (no causal mask) |
| Parameters | ~140M |
| Dimensions | 768 |
| Layers | 12 |
| Attention Heads | 12 |
| FFN Dimension | 3072 |
| Vocabulary | 32,000 (BPE tokenizer) |
| Max Sequence Length | 128 tokens (inference) |
| Activation | GELU |
| Classification Head | Linear(768-768) - Tanh - Dropout - Linear(768-4) |

### Training

| Phase | Data | Steps | Hardware | Time |
|-------|------|-------|----------|------|
| Pre-training (MLM) | English Wikipedia, 2B tokens | 500,000 | NVIDIA L4 24GB | ~48 hours |
| Fine-tuning | 50K synthetic FSI examples | 8,000 | NVIDIA L4 24GB | ~15 minutes |

## Prerequisites

Before deployment, ensure you have:

- AWS CLI v2 configured with credentials that have access to: ECS, ECR, EC2, VPC, ELB, ACM, IAM, CloudWatch, CloudFormation
- Docker installed and running (for building container images)
- OpenSSL (for self-signed certificate generation)
- Git (for cloning the repository)
- HuggingFace CLI (`pip install huggingface_hub`) for model download
- ~10 GB free disk space (for Docker image builds)

## Quick Deploy (Automated)

The fastest way to deploy the entire system. One command handles everything - builds all three images, generates certificates, deploys networking, and starts all services.

```bash
git clone https://github.com/YOUR_USERNAME/compliance-classifier-router.git
cd compliance-classifier-router
chmod +x deploy.sh
./deploy.sh --region ap-south-1
```

This runs 9 steps automatically:
1. Download model weights from HuggingFace
2. Create ECR repositories (3 repos)
3. Login to ECR
4. Build + push classifier image (GPU)
5. Build + push agent image (CPU)
6. Build + push router image (CPU)
7. Generate self-signed TLS certificate + import to ACM
8. Deploy stack-1 (VPC + networking + classifier ECS)
9. Deploy stack-2 (agent + router ECS services)

Total deployment time: ~15-20 minutes. At completion, prints all endpoints.

## Manual Deployment (Step-by-Step)

For environments where automated deployment is not possible or when you need more control over each step.

### Step 1: Clone the repository

```bash
git clone https://github.com/YOUR_USERNAME/compliance-classifier-router.git
cd compliance-classifier-router
```

### Step 2: Download model weights

```bash
chmod +x server/download-model.sh
./server/download-model.sh
```

This downloads the model (~441 MB) and tokenizer (~2 MB) from HuggingFace into the `server/` directory.

### Step 3: Generate TLS certificate

```bash
chmod +x cloudformation-cert/generate-cert.sh
./cloudformation-cert/generate-cert.sh ap-south-1
```

Save the ARN printed in the output - needed for CloudFormation deployment.

### Step 4: Build and push all Docker images

```bash
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGION=ap-south-1

# Login to ECR
aws ecr get-login-password --region $REGION | docker login --username AWS --password-stdin $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com

# Create repositories
aws ecr create-repository --repository-name bert-compliance-classifier-router --region $REGION
aws ecr create-repository --repository-name compliance-agent --region $REGION
aws ecr create-repository --repository-name compliance-router --region $REGION

# Build and push classifier (GPU)
cd server
docker build -t bert-compliance-classifier-router:v1 .
docker tag bert-compliance-classifier-router:v1 $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/bert-compliance-classifier-router:v1
docker push $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/bert-compliance-classifier-router:v1
cd ..

# Build and push agent (CPU)
cd agent
docker build -t compliance-agent:v1 .
docker tag compliance-agent:v1 $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/compliance-agent:v1
docker push $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/compliance-agent:v1
cd ..

# Build and push router (CPU)
cd router
docker build -t compliance-router:v1 .
docker tag compliance-router:v1 $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/compliance-router:v1
docker push $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/compliance-router:v1
cd ..
```

### Step 5: Deploy stack-1 (classifier infrastructure)

```bash
aws cloudformation create-stack \
  --stack-name compliance-router-server \
  --template-body file://cloudformation-cert/stack-1-server.yaml \
  --parameters \
    ParameterKey=ImageURI,ParameterValue=$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/bert-compliance-classifier-router:v1 \
    ParameterKey=CertificateArn,ParameterValue=<YOUR_CERT_ARN> \
  --capabilities CAPABILITY_NAMED_IAM \
  --region $REGION
```

Wait 5-8 minutes. Get the classifier ALB DNS from stack outputs:

```bash
CLASSIFIER_DNS=$(aws cloudformation describe-stacks \
  --stack-name compliance-router-server --region $REGION \
  --query 'Stacks[0].Outputs[?OutputKey==`ClassifierALBDNS`].OutputValue' --output text)
```

### Step 6: Deploy stack-2 (agent + router)

```bash
# Get VPC outputs from stack-1
VPC_ID=$(aws cloudformation describe-stacks --stack-name compliance-router-server --region $REGION --query 'Stacks[0].Outputs[?OutputKey==`VPCId`].OutputValue' --output text)
PUB_A=$(aws cloudformation describe-stacks --stack-name compliance-router-server --region $REGION --query 'Stacks[0].Outputs[?OutputKey==`PublicSubnetA`].OutputValue' --output text)
PUB_B=$(aws cloudformation describe-stacks --stack-name compliance-router-server --region $REGION --query 'Stacks[0].Outputs[?OutputKey==`PublicSubnetB`].OutputValue' --output text)
PRIV_A=$(aws cloudformation describe-stacks --stack-name compliance-router-server --region $REGION --query 'Stacks[0].Outputs[?OutputKey==`PrivateSubnetA`].OutputValue' --output text)
PRIV_B=$(aws cloudformation describe-stacks --stack-name compliance-router-server --region $REGION --query 'Stacks[0].Outputs[?OutputKey==`PrivateSubnetB`].OutputValue' --output text)
TASK_ROLE=$(aws cloudformation describe-stacks --stack-name compliance-router-server --region $REGION --query 'Stacks[0].Outputs[?OutputKey==`TaskExecutionRoleArn`].OutputValue' --output text)

aws cloudformation create-stack \
  --stack-name compliance-router-agent \
  --template-body file://cloudformation-cert/stack-2-agent.yaml \
  --parameters \
    ParameterKey=VpcId,ParameterValue=$VPC_ID \
    ParameterKey=PublicSubnetA,ParameterValue=$PUB_A \
    ParameterKey=PublicSubnetB,ParameterValue=$PUB_B \
    ParameterKey=PrivateSubnetA,ParameterValue=$PRIV_A \
    ParameterKey=PrivateSubnetB,ParameterValue=$PRIV_B \
    ParameterKey=CertificateArn,ParameterValue=<YOUR_CERT_ARN> \
    ParameterKey=TaskExecutionRoleArn,ParameterValue=$TASK_ROLE \
    ParameterKey=ClassifierURL,ParameterValue=https://$CLASSIFIER_DNS \
    ParameterKey=AgentImageURI,ParameterValue=$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/compliance-agent:v1 \
    ParameterKey=RouterImageURI,ParameterValue=$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/compliance-router:v1 \
  --capabilities CAPABILITY_NAMED_IAM \
  --region $REGION
```

### Step 7: Verify deployment

```bash
SERVICE_DNS=$(aws cloudformation describe-stacks --stack-name compliance-router-agent --region $REGION --query 'Stacks[0].Outputs[?OutputKey==`ServiceALBDNS`].OutputValue' --output text)

# Test router
curl -k https://$SERVICE_DNS/health

# Test classification via agent
curl -k -X POST https://$SERVICE_DNS/classify \
  -H "Content-Type: application/json" \
  -d '{"prompt": "Check balance for Amit Patel account 4532-8876-1234"}'

# Test full chat flow (requires LLM endpoints configured)
curl -k -X POST https://$SERVICE_DNS/chat \
  -H "Content-Type: application/json" \
  -d '{"prompt": "What is the current repo rate"}'
```

## API Reference

### Classifier Service (port 8000)

| Method | Path | Description |
|--------|------|-------------|
| POST | /route | Classify single query |
| POST | /route/batch | Classify multiple queries |
| GET | /health | Health check (model loaded, GPU status) |
| GET | /metrics | Performance metrics (latency, QPS, label distribution) |

### Agent Service (port 8001)

| Method | Path | Description |
|--------|------|-------------|
| POST | /classify | Classify prompt via classifier, apply threshold, return result |
| GET | /health | Health check (agent running, classifier reachable) |
| GET | /metrics | Agent metrics (requests, errors, fallback count) |

### Router Service (port 8002)

| Method | Path | Description |
|--------|------|-------------|
| POST | /chat | Full flow: classify + route to LLM + return answer |
| GET | /health | Health check (router running, agent reachable, LLM endpoints) |
| GET | /metrics | Router metrics (requests, LLM calls, errors, latency breakdown) |

### Example: POST /chat

**Request:**
```json
{"prompt": "Check balance for Amit Patel account 4532-8876-1234", "user_id": "u123"}
```

**Response:**
```json
{
  "answer": "Your account balance is Rs. 45,230.00",
  "prompt": "Check balance for Amit Patel account 4532-8876-1234",
  "routing": {
    "label": "simple_pii",
    "confidence": 100.0,
    "llm_endpoint": "https://local-llm/generate",
    "data_residency": "in-country",
    "model_tier": "small"
  },
  "metadata": {
    "request_id": "a3f2b1c8",
    "classifier_latency_ms": 7.2,
    "llm_latency_ms": 450.0,
    "total_latency_ms": 462.5
  }
}
```

### Example: POST /classify

**Request:**
```json
{"prompt": "Design fraud detection system for UPI transactions", "request_id": "req-001"}
```

**Response:**
```json
{
  "prompt": "Design fraud detection system for UPI transactions",
  "label": "complex_no_pii",
  "confidence": 99.8,
  "probabilities": {
    "simple_no_pii": 0.1,
    "simple_pii": 0.0,
    "complex_no_pii": 99.8,
    "complex_pii": 0.1
  },
  "request_id": "req-001",
  "metrics": {
    "latency_ms": 7.5,
    "classifier_latency_ms": 7.2,
    "token_count": 9,
    "fallback": false
  }
}
```

## CloudFormation Parameters

### stack-1-server.yaml (Classifier Infrastructure)

| Parameter | Default | Required | Description |
|-----------|---------|----------|-------------|
| VpcCidr | 10.50.0.0/16 | No | VPC CIDR block |
| PublicSubnetACidr | 10.50.0.0/24 | No | Public subnet A |
| PublicSubnetBCidr | 10.50.1.0/24 | No | Public subnet B |
| PrivateSubnetACidr | 10.50.10.0/24 | No | Private subnet A |
| PrivateSubnetBCidr | 10.50.11.0/24 | No | Private subnet B |
| InstanceType | g4dn.xlarge | No | GPU instance (g4dn/g5/g6/c5 options) |
| DesiredCapacity | 1 | No | ECS instance count |
| MaxCapacity | 2 | No | Auto-scaling max |
| ImageURI | - | **Yes** | Classifier ECR image URI |
| CertificateArn | - | **Yes** | ACM certificate ARN |
| ContainerPort | 8000 | No | Container port |
| HealthCheckPath | /health | No | Health check path |
| EnvironmentName | production | No | Environment tag |

### stack-2-agent.yaml (Agent + Router Services)

| Parameter | Default | Required | Description |
|-----------|---------|----------|-------------|
| VpcId | - | **Yes** | VPC ID from stack-1 |
| PublicSubnetA/B | - | **Yes** | Subnet IDs from stack-1 |
| PrivateSubnetA/B | - | **Yes** | Subnet IDs from stack-1 |
| CertificateArn | - | **Yes** | Same cert as stack-1 |
| TaskExecutionRoleArn | - | **Yes** | From stack-1 |
| ClassifierURL | - | **Yes** | Classifier ALB HTTPS endpoint |
| AgentImageURI | - | **Yes** | Agent ECR image |
| RouterImageURI | - | **Yes** | Router ECR image |
| InstanceType | t3.medium | No | CPU instance |
| LLMSmallLocal | '' | No | Small model local endpoint |
| LLMSmallCRIS | '' | No | Small model cross-region endpoint |
| LLMLargeLocal | '' | No | Large model local endpoint |
| LLMLargeCRIS | '' | No | Large model cross-region endpoint |

## Configuration

All routing decisions are driven by environment variables. Change routing without rebuilding any image.

### Agent Environment Variables

| Variable | Description | Default |
|----------|-------------|---------|
| CLASSIFIER_URL | Classifier HTTPS endpoint | https://localhost:8000 |
| CLASSIFIER_TIMEOUT | Seconds before classifier timeout | 5 |
| CONFIDENCE_THRESHOLD | Below this, use fallback label | 70.0 |
| FALLBACK_LABEL | Safest route when uncertain | complex_pii |

### Router Environment Variables

| Variable | Description | Default |
|----------|-------------|---------|
| AGENT_URL | Agent HTTPS endpoint | https://localhost:8001 |
| AGENT_TIMEOUT | Seconds before agent timeout | 10 |
| LLM_TIMEOUT | Seconds before LLM timeout | 30 |
| LLM_SMALL_LOCAL | Small model, local endpoint | (empty) |
| LLM_SMALL_CRIS | Small model, cross-region endpoint | (empty) |
| LLM_LARGE_LOCAL | Large model, local endpoint | (empty) |
| LLM_LARGE_CRIS | Large model, cross-region endpoint | (empty) |

## Security

The system follows defense-in-depth principles:

- All ECS instances run in private subnets with no public IP addresses
- Internet access is provided via NAT Gateway only (required for initial ECR image pull)
- The classifier ALB is internal - not accessible from outside the VPC
- All inter-service communication uses HTTPS with TLS 1.3
- Security groups enforce strict traffic flow: only the ALB can reach ECS instances
- IAM roles follow least privilege: ECS container service role + SSM for management
- Model weights are not included in source code - downloaded at build time from private HuggingFace repo

## Monitoring

Each service exposes a `/metrics` endpoint with production-grade observability:

- Request count and error count
- Latency percentiles (p50, p95, p99)
- Label distribution (routing pattern visibility)
- Uptime tracking
- LLM call success/failure counts (router)
- Fallback trigger count (agent)

Additionally, CloudFormation configures:
- CloudWatch Logs for all container stdout/stderr
- ECS Container Insights for CPU/memory metrics
- ALB access logs and target health checks

## Updating Services

### Update the model (new training):
```bash
# Build new image with updated model
cd server && docker build -t bert-compliance-classifier-router:v2 . && cd ..
docker push $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/bert-compliance-classifier-router:v2

# Update CloudFormation with new image tag
aws cloudformation update-stack --stack-name compliance-router-server \
  --use-previous-template \
  --parameters ParameterKey=ImageURI,ParameterValue=...:v2 \
    ParameterKey=CertificateArn,UsePreviousValue=true \
  --capabilities CAPABILITY_NAMED_IAM --region $REGION
```

### Update routing logic (no model change):
```bash
# Rebuild router image only
cd router && docker build -t compliance-router:v2 . && cd ..
docker push $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/compliance-router:v2
# Update stack-2 with new RouterImageURI
```

### Change LLM endpoints (no rebuild):
Update environment variables in the ECS task definition via CloudFormation parameter override. No image rebuild needed.

All updates use ECS rolling deployment - zero downtime.

## Cost Estimate

| Component | Monthly (testing) | Monthly (production HA) |
|-----------|------------------|------------------------|
| Classifier (g4dn.xlarge) | $380 | $760 (2 instances) |
| Agent + Router (t3.medium) | $30 | $60 (2 instances) |
| NAT Gateway | $35 | $35 |
| ALBs (2) | $40 | $40 |
| CloudWatch Logs | $5 | $10 |
| ECR Storage | $1 | $1 |
| **Total** | **~$491** | **~$906** |

Cost optimization options:
- Use Spot Instances for classifier (70% savings - ~$114/month instead of $380)
- Use CPU instance (c5.xlarge at $0.17/hr) if 72ms latency is acceptable
- Scale to zero at night using scheduled scaling

## Cleanup

Delete resources in reverse order to avoid dependency errors:

```bash
aws cloudformation delete-stack --stack-name compliance-router-agent --region $REGION
# Wait for deletion to complete
aws cloudformation delete-stack --stack-name compliance-router-server --region $REGION
# Optionally delete ECR repositories
aws ecr delete-repository --repository-name bert-compliance-classifier-router --force --region $REGION
aws ecr delete-repository --repository-name compliance-agent --force --region $REGION
aws ecr delete-repository --repository-name compliance-router --force --region $REGION
```

## HuggingFace Model

The trained model is available on HuggingFace:

**Repository:** [deycoding/deycoding-compliance-classifier-router](https://huggingface.co/deycoding/deycoding-compliance-classifier-router)

| File | Size | Description |
|------|------|-------------|
| deycoding.compliance-classifier-in-1-0.pt | ~441 MB | Model weights (PyTorch state_dict) |
| deycoding.compliance-classifier-in-1-0.json | ~2 MB | BPE Tokenizer (32K vocab) |

To download manually:
```bash
pip install huggingface_hub
huggingface-cli download deycoding/deycoding-compliance-classifier-router
```

## License

CC-BY-NC-4.0 (Creative Commons Attribution Non-Commercial 4.0 International)

You may use, share, and adapt this work for non-commercial purposes with appropriate attribution. Commercial use requires written permission from the author.

## Author

**Abhishek Dey**
- HuggingFace: [deycoding](https://huggingface.co/deycoding)

## Citation

```bibtex
@misc{dey2026classifier,
  title={Indian Compliance Classifier Router: Multi-Tier LLM Routing for Regulated Industries},
  author={Abhishek Dey},
  year={2026},
  url={https://huggingface.co/deycoding/deycoding-compliance-classifier-router}
}
```
