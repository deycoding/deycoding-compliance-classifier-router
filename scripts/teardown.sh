#!/bin/bash
# Teardown - deletes all deployed resources
# Usage: ./scripts/teardown.sh

set -e

SCRIPT_NAME="teardown.sh"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT_DIR/config.env"
STATUS_LOG="$ROOT_DIR/status.log"
STATE_FILE="$ROOT_DIR/.deploy-state.json"

echo "========================================="
echo "  Teardown"
echo "  Region: $REGION | Prefix: $PROJECT_PREFIX"
echo "========================================="
echo ""
read -p "  This will DELETE all resources. Continue? (yes/no): " CONFIRM
if [ "$CONFIRM" != "yes" ]; then
  echo "  Aborted."
  exit 0
fi
echo ""

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $SCRIPT_NAME | $1" >> "$STATUS_LOG"; echo "$1"; }
log "STARTED | teardown region=$REGION, prefix=$PROJECT_PREFIX"

# Step 1: Delete stack-2
echo "[1/4] Deleting agent+router stack..."
aws cloudformation delete-stack --stack-name ${PROJECT_PREFIX}-agent --region $REGION 2>/dev/null || echo "  Not found, skipping."
aws cloudformation wait stack-delete-complete --stack-name ${PROJECT_PREFIX}-agent --region $REGION 2>/dev/null || true
echo "  Done."

# Step 2: Delete stack-1
echo "[2/4] Deleting classifier stack..."
aws cloudformation delete-stack --stack-name ${PROJECT_PREFIX}-server --region $REGION 2>/dev/null || echo "  Not found, skipping."
aws cloudformation wait stack-delete-complete --stack-name ${PROJECT_PREFIX}-server --region $REGION 2>/dev/null || true
echo "  Done."

# Step 3: Delete ECR repos
echo "[3/4] Deleting ECR repositories..."
aws ecr delete-repository --repository-name ${PROJECT_PREFIX}-classifier --region $REGION --force 2>/dev/null || echo "  Not found"
aws ecr delete-repository --repository-name ${PROJECT_PREFIX}-agent --region $REGION --force 2>/dev/null || echo "  Not found"
aws ecr delete-repository --repository-name ${PROJECT_PREFIX}-router --region $REGION --force 2>/dev/null || echo "  Not found"
echo "  Done."

# Step 4: Clean local files
echo "[4/4] Cleaning local state..."
[ -f "$STATE_FILE" ] && rm "$STATE_FILE" && echo "  Removed .deploy-state.json"
[ -f "$ROOT_DIR/server/deycoding.compliance-classifier-in-1-0.pt" ] && rm "$ROOT_DIR/server/deycoding.compliance-classifier-in-1-0.pt" && echo "  Removed model file"
[ -f "$ROOT_DIR/server/deycoding.compliance-classifier-in-1-0.json" ] && rm "$ROOT_DIR/server/deycoding.compliance-classifier-in-1-0.json" && echo "  Removed tokenizer file"
echo "  Done."

log "COMPLETED | all resources deleted in $REGION"
echo ""
echo "✅ TEARDOWN COMPLETE. All resources deleted in $REGION."
