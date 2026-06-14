#!/bin/bash
# 02 - Build Docker images and push to ECR
# Usage: ./scripts/02-build-and-push.sh

set -e

SCRIPT_NAME="02-build-and-push.sh"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT_DIR/config.env"
STATUS_LOG="$ROOT_DIR/status.log"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_BASE="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com"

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

# === STEP 1: ECR Login ===
echo ""
echo "[1/4] Logging into ECR..."
aws ecr get-login-password --region $REGION | docker login --username AWS --password-stdin $ECR_BASE

# === STEP 2: Build + push server ===
echo ""
echo "[2/4] Building classifier image..."
cd "$ROOT_DIR/server"
docker build -t ${PROJECT_PREFIX}-classifier:v1 .
docker tag ${PROJECT_PREFIX}-classifier:v1 $ECR_BASE/${PROJECT_PREFIX}-classifier:v1
echo "  Pushing..."
docker push $ECR_BASE/${PROJECT_PREFIX}-classifier:v1

# === STEP 3: Build + push agent ===
echo ""
echo "[3/4] Building agent image..."
cd "$ROOT_DIR/agent"
docker build -t ${PROJECT_PREFIX}-agent:v1 .
docker tag ${PROJECT_PREFIX}-agent:v1 $ECR_BASE/${PROJECT_PREFIX}-agent:v1
echo "  Pushing..."
docker push $ECR_BASE/${PROJECT_PREFIX}-agent:v1

# === STEP 4: Build + push router ===
echo ""
echo "[4/4] Building router image..."
cd "$ROOT_DIR/router"
docker build -t ${PROJECT_PREFIX}-router:v1 .
docker tag ${PROJECT_PREFIX}-router:v1 $ECR_BASE/${PROJECT_PREFIX}-router:v1
echo "  Pushing..."
docker push $ECR_BASE/${PROJECT_PREFIX}-router:v1

cd "$ROOT_DIR"

# === DONE ===
log "COMPLETED | 3 images pushed to $ECR_BASE"
echo ""
echo "✅ COMPLETED. Next: run ./scripts/03-deploy-classifier.sh"
