#!/bin/bash
# 04 - Deploy Stack-2 (agent + router on CPU)
# Usage: ./scripts/04-deploy-services.sh
# Requires: .deploy-state.json from 03-deploy-classifier.sh

set -e

SCRIPT_NAME="04-deploy-services.sh"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT_DIR/config.env"
STATUS_LOG="$ROOT_DIR/status.log"
STATE_FILE="$ROOT_DIR/.deploy-state.json"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
STACK_NAME="${PROJECT_PREFIX}-agent"
ECR_BASE="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $SCRIPT_NAME | $1" >> "$STATUS_LOG"; echo "$1"; }

# === PRE-CHECK: State file exists and stack-1 is complete ===
if [ ! -f "$STATE_FILE" ]; then
  log "FAILED | .deploy-state.json not found. Run 03-deploy-classifier.sh first."
  exit 1
fi

STACK1_STATUS=$(python3 -c "import json; print(json.load(open('$STATE_FILE'))['stack1_status'])" 2>/dev/null || echo "")
if [ "$STACK1_STATUS" != "COMPLETE" ]; then
  log "FAILED | Stack-1 not complete (status: $STACK1_STATUS). Run 03-deploy-classifier.sh first."
  exit 1
fi

# Validate region matches state file
STATE_REGION=$(python3 -c "import json; print(json.load(open('$STATE_FILE'))['region'])" 2>/dev/null || echo "")
if [ "$STATE_REGION" != "$REGION" ]; then
  log "FAILED | Region mismatch. State file has '$STATE_REGION' but config.env has '$REGION'. Update config.env or re-run 03."
  exit 1
fi

# === READ STATE ===
read_state() { python3 -c "import json; print(json.load(open('$STATE_FILE'))['$1'])"; }

CLASSIFIER_DNS=$(read_state classifier_alb_dns)
VPC_ID=$(read_state vpc_id)
PUB_A=$(read_state public_subnet_a)
PUB_B=$(read_state public_subnet_b)
PRIV_A=$(read_state private_subnet_a)
PRIV_B=$(read_state private_subnet_b)
VPC_CIDR_STATE=$(read_state vpc_cidr)
TASK_EXEC_ROLE=$(read_state task_execution_role_arn)
CERT_ARN=$(read_state certificate_arn)

log "STARTED | region=$REGION, stack=$STACK_NAME"

# === DEPLOY STACK-2 ===
echo ""
echo "[1/1] Deploying agent + router services (this takes 5-8 minutes)..."
AGENT_IMAGE="$ECR_BASE/${PROJECT_PREFIX}-agent:v1"
ROUTER_IMAGE="$ECR_BASE/${PROJECT_PREFIX}-router:v1"

aws cloudformation deploy \
  --stack-name $STACK_NAME \
  --template-file "$ROOT_DIR/cloudformation/stack-2-agent.yaml" \
  --parameter-overrides \
    AgentImageURI=$AGENT_IMAGE \
    RouterImageURI=$ROUTER_IMAGE \
    ClassifierURL=https://$CLASSIFIER_DNS \
    CertificateArn=$CERT_ARN \
    VpcId=$VPC_ID \
    PublicSubnetA=$PUB_A \
    PublicSubnetB=$PUB_B \
    PrivateSubnetA=$PRIV_A \
    PrivateSubnetB=$PRIV_B \
    VpcCidr=$VPC_CIDR_STATE \
    TaskExecutionRoleArn=$TASK_EXEC_ROLE \
    InstanceTypes=$INSTANCE_TYPE_AGENT \
    AgentPort=$AGENT_PORT \
    RouterPort=$ROUTER_PORT \
    HealthCheckPath=$HEALTH_CHECK_PATH \
    EnvironmentName=$ENVIRONMENT \
  --capabilities CAPABILITY_NAMED_IAM \
  --region $REGION \
  --no-fail-on-empty-changeset

# === GET SERVICE ALB ===
AGENT_DNS=$(aws cloudformation describe-stacks \
  --stack-name $STACK_NAME --region $REGION \
  --query 'Stacks[0].Outputs[?OutputKey==`AgentALBDNS`].OutputValue' --output text 2>/dev/null || echo "check console")

# === DONE ===
log "COMPLETED | stack=$STACK_NAME, services=https://$AGENT_DNS"
echo ""
echo "========================================="
echo "  DEPLOYMENT COMPLETE"
echo "========================================="
echo ""
echo "  Classifier: https://$CLASSIFIER_DNS/health"
echo "  Services:   https://$AGENT_DNS/health"
echo ""
echo "  Test:"
echo "    curl -k https://$CLASSIFIER_DNS/health"
echo "    curl -k -X POST https://$CLASSIFIER_DNS/route -H 'Content-Type: application/json' -d '{\"query\": \"My PAN is ABCDE1234F\"}'"
echo "    curl -k -X POST https://$AGENT_DNS/chat -H 'Content-Type: application/json' -d '{\"prompt\": \"What is repo rate?\"}'"
echo ""
echo "✅ ALL DEPLOYMENTS COMPLETE."
