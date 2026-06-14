#!/bin/bash
# 03 - Generate TLS cert + Deploy Stack-1 (classifier on GPU)
# Usage: ./scripts/03-deploy-classifier.sh --region <aws-region>

set -e

SCRIPT_NAME="03-deploy-classifier.sh"
REGION="ap-south-1"
while [[ "$#" -gt 0 ]]; do
  case $1 in --region) REGION="$2"; shift ;; *) echo "Unknown: $1"; exit 1 ;; esac
  shift
done

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
STATUS_LOG="$ROOT_DIR/status.log"
STATE_FILE="$ROOT_DIR/.deploy-state.json"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
STACK_NAME="compliance-router-server"
SERVER_IMAGE="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/compliance-classifier-server:v1"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $SCRIPT_NAME | $1" >> "$STATUS_LOG"; echo "$1"; }

# === PRE-CHECK ===
IMAGE_CHECK=$(aws ecr describe-images --repository-name compliance-classifier-server --region $REGION --query 'imageDetails[0].imageTags' --output text 2>/dev/null || echo "")
if [ -z "$IMAGE_CHECK" ]; then
  log "FAILED | Server image not in ECR. Run 02-build-and-push.sh first."
  exit 1
fi

log "STARTED | region=$REGION, stack=$STACK_NAME"

# === STEP 1: Generate TLS certificate ===
echo ""
echo "[1/2] Generating TLS certificate..."
chmod +x "$ROOT_DIR/cloudformation/generate-cert.sh"
CERT_ARN=$("$ROOT_DIR/cloudformation/generate-cert.sh" $REGION 2>/dev/null | grep "ARN:" | awk '{print $2}')
if [ -z "$CERT_ARN" ]; then
  # Fallback: try to get from output directly
  CERT_ARN=$(aws acm list-certificates --region $REGION --query 'CertificateSummaryList[?DomainName==`compliance-router.internal`].CertificateArn' --output text | head -1)
fi
if [ -z "$CERT_ARN" ]; then
  log "FAILED | Certificate generation failed."
  exit 1
fi
echo "  Certificate ARN: $CERT_ARN"

# === STEP 2: Deploy Stack-1 ===
echo ""
echo "[2/2] Deploying classifier infrastructure (this takes 5-8 minutes)..."
aws cloudformation deploy \
  --stack-name $STACK_NAME \
  --template-file "$ROOT_DIR/cloudformation/stack-1-server.yaml" \
  --parameter-overrides \
    ImageURI=$SERVER_IMAGE \
    CertificateArn=$CERT_ARN \
  --capabilities CAPABILITY_NAMED_IAM \
  --region $REGION \
  --no-fail-on-empty-changeset

# === FETCH OUTPUTS & SAVE STATE ===
get_output() { aws cloudformation describe-stacks --stack-name $STACK_NAME --region $REGION --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }

CLASSIFIER_DNS=$(get_output ClassifierALBDNS)
VPC_ID=$(get_output VPCId)
PUB_A=$(get_output PublicSubnetA)
PUB_B=$(get_output PublicSubnetB)
PRIV_A=$(get_output PrivateSubnetA)
PRIV_B=$(get_output PrivateSubnetB)
VPC_CIDR=$(get_output VpcCidr)
TASK_EXEC_ROLE=$(get_output TaskExecutionRoleArn)

cat > "$STATE_FILE" << EOF
{
  "region": "$REGION",
  "account_id": "$ACCOUNT_ID",
  "stack1_status": "COMPLETE",
  "stack_name": "$STACK_NAME",
  "classifier_alb_dns": "$CLASSIFIER_DNS",
  "vpc_id": "$VPC_ID",
  "public_subnet_a": "$PUB_A",
  "public_subnet_b": "$PUB_B",
  "private_subnet_a": "$PRIV_A",
  "private_subnet_b": "$PRIV_B",
  "vpc_cidr": "$VPC_CIDR",
  "task_execution_role_arn": "$TASK_EXEC_ROLE",
  "certificate_arn": "$CERT_ARN",
  "server_image": "$SERVER_IMAGE",
  "timestamp": "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
}
EOF

# === DONE ===
log "COMPLETED | stack=$STACK_NAME, classifier=https://$CLASSIFIER_DNS"
echo ""
echo "  Classifier ALB: https://$CLASSIFIER_DNS"
echo ""
echo "✅ COMPLETED. Next: run ./scripts/04-deploy-services.sh --region $REGION"
