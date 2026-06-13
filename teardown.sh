#!/bin/bash
# Compliance Classifier Router - Teardown (deletes all deployed resources)
# Usage: ./teardown.sh --region <aws-region>
# Example: ./teardown.sh --region us-west-2

set -e

REGION="ap-south-1"
while [[ "$#" -gt 0 ]]; do
  case $1 in
    --region) REGION="$2"; shift ;;
    *) echo "Unknown parameter: $1"; exit 1 ;;
  esac
  shift
done

STACK_SERVER="compliance-router-server"
STACK_AGENT="compliance-router-agent"
SERVER_REPO="compliance-classifier-server"
AGENT_REPO="compliance-agent"
ROUTER_REPO="compliance-router"

echo "========================================="
echo "  Compliance Classifier Router - Teardown"
echo "========================================="
echo "  Region: $REGION"
echo "========================================="
echo ""
read -p "  This will DELETE all resources. Continue? (yes/no): " CONFIRM
if [ "$CONFIRM" != "yes" ]; then
  echo "  Aborted."
  exit 0
fi
echo ""

# Step 1: Delete agent stack
echo "[1/4] Deleting agent stack..."
aws cloudformation delete-stack --stack-name $STACK_AGENT --region $REGION 2>/dev/null || echo "  Stack not found, skipping."
aws cloudformation wait stack-delete-complete --stack-name $STACK_AGENT --region $REGION 2>/dev/null || true
echo "  Done."
echo ""

# Step 2: Delete server stack
echo "[2/4] Deleting server stack..."
aws cloudformation delete-stack --stack-name $STACK_SERVER --region $REGION 2>/dev/null || echo "  Stack not found, skipping."
aws cloudformation wait stack-delete-complete --stack-name $STACK_SERVER --region $REGION 2>/dev/null || true
echo "  Done."
echo ""

# Step 3: Delete ECR repositories
echo "[3/4] Deleting ECR repositories..."
aws ecr delete-repository --repository-name $SERVER_REPO --region $REGION --force 2>/dev/null || echo "  $SERVER_REPO not found"
aws ecr delete-repository --repository-name $AGENT_REPO --region $REGION --force 2>/dev/null || echo "  $AGENT_REPO not found"
aws ecr delete-repository --repository-name $ROUTER_REPO --region $REGION --force 2>/dev/null || echo "  $ROUTER_REPO not found"
echo "  Done."
echo ""

# Step 4: Clean up local model files
echo "[4/4] Cleaning local model files..."
rm -f server/deycoding.compliance-classifier-in-1-0.pt
rm -f server/deycoding.compliance-classifier-in-1-0.json
echo "  Done."
echo ""

echo "========================================="
echo "  TEARDOWN COMPLETE"
echo "========================================="
echo "  All resources deleted in $REGION"
echo "========================================="
