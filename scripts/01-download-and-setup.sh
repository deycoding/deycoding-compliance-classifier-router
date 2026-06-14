#!/bin/bash
# 01 - Download model weights + Create ECR repositories
# Usage: ./scripts/01-download-and-setup.sh

set -e

SCRIPT_NAME="01-download-and-setup.sh"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT_DIR/config.env"
STATUS_LOG="$ROOT_DIR/status.log"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $SCRIPT_NAME | $1" >> "$STATUS_LOG"; echo "$1"; }

# === PRE-CHECK ===
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)
if [ -z "$ACCOUNT_ID" ]; then
  log "FAILED | AWS credentials not configured. Run: aws configure or attach IAM role."
  exit 1
fi

log "STARTED | region=$REGION, account=$ACCOUNT_ID"

# === STEP 1: Download model ===
echo ""
echo "[1/2] Downloading model weights..."
if [ -f "$ROOT_DIR/server/deycoding.compliance-classifier-in-1-0.pt" ]; then
  echo "  Model already exists, skipping."
else
  chmod +x "$ROOT_DIR/server/download-model.sh"
  cd "$ROOT_DIR/server" && ./download-model.sh && cd "$ROOT_DIR"
fi

# === STEP 2: Create ECR repos ===
echo ""
echo "[2/2] Creating ECR repositories..."
aws ecr create-repository --repository-name ${PROJECT_PREFIX}-classifier --region $REGION 2>/dev/null || echo "  ${PROJECT_PREFIX}-classifier already exists"
aws ecr create-repository --repository-name ${PROJECT_PREFIX}-agent --region $REGION 2>/dev/null || echo "  ${PROJECT_PREFIX}-agent already exists"
aws ecr create-repository --repository-name ${PROJECT_PREFIX}-router --region $REGION 2>/dev/null || echo "  ${PROJECT_PREFIX}-router already exists"

# === DONE ===
log "COMPLETED | model downloaded, 3 ECR repos ready in $REGION"
echo ""
echo "✅ COMPLETED. Next: run ./scripts/02-build-and-push.sh"
