#!/bin/bash
# 02 - Build Docker images and push to ECR
# Usage: ./scripts/02-build-and-push.sh --region <aws-region>

set -e

SCRIPT_NAME="02-build-and-push.sh"
REGION="ap-south-1"
while [[ "$#" -gt 0 ]]; do
  case $1 in --region) REGION="$2"; shift ;; *) echo "Unknown: $1"; exit 1 ;; esac
  shift
done

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
STATUS_LOG="$ROOT_DIR/status.log"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $SCRIPT_NAME | $1" >> "$STATUS_LOG"; echo "$1"; }

# === PRE-CHECK ===
if ! docker info > /dev/null 2>&1; then
  log "FAILED | Docker is not running. Start Docker first."
  exit 1
fi

if [ ! -f "$ROOT_DIR/server/deycoding.compliance-classifier-in-1-0.pt" ]; then
  log "FAILED | Model file not found. Run 01-download-and-setup.sh first."
  exit 1
fi

log "STARTED | region=$REGION, account=$ACCOUNT_ID"

SERVER_REPO="compliance-classifier-server"
AGENT_REPO="compliance-agent"
ROUTER_REPO="compliance-router"
ECR_BASE="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com"

# === STEP 1: ECR Login ===
echo ""
echo "[1/4] Logging into ECR..."
aws ecr get-login-password --region $REGION | docker login --username AWS --password-stdin $ECR_BASE

# === STEP 2: Build + push server ===
echo ""
echo "[2/4] Building server image..."
cd "$ROOT_DIR/server"
docker build -t $SERVER_REPO:v1 .
docker tag $SERVER_REPO:v1 $ECR_BASE/$SERVER_REPO:v1
echo "  Pushing..."
docker push $ECR_BASE/$SERVER_REPO:v1

# === STEP 3: Build + push agent ===
echo ""
echo "[3/4] Building agent image..."
cd "$ROOT_DIR/agent"
docker build -t $AGENT_REPO:v1 .
docker tag $AGENT_REPO:v1 $ECR_BASE/$AGENT_REPO:v1
echo "  Pushing..."
docker push $ECR_BASE/$AGENT_REPO:v1

# === STEP 4: Build + push router ===
echo ""
echo "[4/4] Building router image..."
cd "$ROOT_DIR/router"
docker build -t $ROUTER_REPO:v1 .
docker tag $ROUTER_REPO:v1 $ECR_BASE/$ROUTER_REPO:v1
echo "  Pushing..."
docker push $ECR_BASE/$ROUTER_REPO:v1

cd "$ROOT_DIR"

# === DONE ===
log "COMPLETED | 3 images pushed to $ECR_BASE"
echo ""
echo "✅ COMPLETED. Next: run ./scripts/03-deploy-classifier.sh --region $REGION"
