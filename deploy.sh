#!/bin/bash
# Compliance Classifier Router - Automated Deployment
# Usage: ./deploy.sh --region <aws-region>
# Example: ./deploy.sh --region ap-south-1

set -e

# === PARSE ARGUMENTS ===
REGION="ap-south-1"
while [[ "$#" -gt 0 ]]; do
  case $1 in
    --region) REGION="$2"; shift ;;
    *) echo "Unknown parameter: $1"; exit 1 ;;
  esac
  shift
done

# === VARIABLES ===
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
SERVER_REPO="compliance-classifier-server"
AGENT_REPO="compliance-agent"
ROUTER_REPO="compliance-router"
STACK_SERVER="compliance-router-server"
STACK_AGENT="compliance-router-agent"
SERVER_IMAGE="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/$SERVER_REPO:v1"

echo "========================================="
echo "  Compliance Classifier Router - Deploy"
echo "========================================="
echo "  Account:  $ACCOUNT_ID"
echo "  Region:   $REGION"
echo "========================================="
echo ""

# === STEP 1: Download model weights ===
echo "[1/8] Downloading model weights..."
if [ ! -f server/deycoding.compliance-classifier-in-1-0.pt ]; then
  chmod +x server/download-model.sh
  ./server/download-model.sh
else
  echo "  Model already exists, skipping download."
fi
echo ""

# === STEP 2: Create ECR repositories ===
echo "[2/8] Creating ECR repositories..."
aws ecr create-repository --repository-name $SERVER_REPO --region $REGION 2>/dev/null || echo "  $SERVER_REPO already exists"
aws ecr create-repository --repository-name $AGENT_REPO --region $REGION 2>/dev/null || echo "  $AGENT_REPO already exists"
aws ecr create-repository --repository-name $ROUTER_REPO --region $REGION 2>/dev/null || echo "  $ROUTER_REPO already exists"
echo ""

# === STEP 3: Login to ECR ===
echo "[3/8] Logging into ECR..."
aws ecr get-login-password --region $REGION | docker login --username AWS --password-stdin $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com
echo ""

# === STEP 4: Build and push server image ===
echo "[4/8] Building server image..."
cd server
docker build -t $SERVER_REPO:v1 .
docker tag $SERVER_REPO:v1 $SERVER_IMAGE
echo "  Pushing to ECR..."
docker push $SERVER_IMAGE
cd ..
echo ""

# === STEP 5: Build and push agent image ===
echo "[5/9] Building agent image..."
cd agent
docker build -t $AGENT_REPO:v1 .
docker tag $AGENT_REPO:v1 $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/$AGENT_REPO:v1
echo "  Pushing to ECR..."
docker push $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/$AGENT_REPO:v1
cd ..
echo ""

# === STEP 6: Build and push router image ===
echo "[6/9] Building router image..."
cd router
docker build -t $ROUTER_REPO:v1 .
docker tag $ROUTER_REPO:v1 $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/$ROUTER_REPO:v1
echo "  Pushing to ECR..."
docker push $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/$ROUTER_REPO:v1
cd ..
echo ""

# === STEP 7: Generate and import certificate ===
echo "[7/9] Generating TLS certificate..."
chmod +x cloudformation-cert/generate-cert.sh
CERT_ARN=$(./cloudformation-cert/generate-cert.sh $REGION 2>/dev/null | grep "ARN:" | awk '{print $2}')
if [ -z "$CERT_ARN" ]; then
  echo "  ERROR: Certificate generation failed"
  exit 1
fi
echo "  Certificate ARN: $CERT_ARN"
echo ""

# === STEP 8: Deploy stack-1 (server) ===
echo "[8/9] Deploying server infrastructure..."
aws cloudformation deploy \
  --stack-name $STACK_SERVER \
  --template-file cloudformation-cert/stack-1-server.yaml \
  --parameter-overrides \
    ImageURI=$SERVER_IMAGE \
    CertificateArn=$CERT_ARN \
  --capabilities CAPABILITY_NAMED_IAM \
  --region $REGION \
  --no-fail-on-empty-changeset

echo "  Waiting for stack to complete..."
aws cloudformation wait stack-create-complete --stack-name $STACK_SERVER --region $REGION 2>/dev/null || true

CLASSIFIER_DNS=$(aws cloudformation describe-stacks \
  --stack-name $STACK_SERVER --region $REGION \
  --query 'Stacks[0].Outputs[?OutputKey==`ClassifierALBDNS`].OutputValue' --output text)
echo "  Classifier ALB: $CLASSIFIER_DNS"
echo ""

# === STEP 9: Deploy stack-2 (agent + router) ===
echo "[9/9] Deploying agent + router services..."
ROUTER_IMAGE="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/$ROUTER_REPO:v1"

# Fetch stack-1 outputs
get_output() { aws cloudformation describe-stacks --stack-name $STACK_SERVER --region $REGION --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }
VPC_ID=$(get_output VPCId)
PUB_A=$(get_output PublicSubnetA)
PUB_B=$(get_output PublicSubnetB)
PRIV_A=$(get_output PrivateSubnetA)
PRIV_B=$(get_output PrivateSubnetB)
VPC_CIDR=$(get_output VpcCidr)
TASK_EXEC_ROLE=$(get_output TaskExecutionRoleArn)

aws cloudformation deploy \
  --stack-name $STACK_AGENT \
  --template-file cloudformation-cert/stack-2-agent.yaml \
  --parameter-overrides \
    AgentImageURI=$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/$AGENT_REPO:v1 \
    RouterImageURI=$ROUTER_IMAGE \
    ClassifierURL=https://$CLASSIFIER_DNS \
    CertificateArn=$CERT_ARN \
    VpcId=$VPC_ID \
    PublicSubnetA=$PUB_A \
    PublicSubnetB=$PUB_B \
    PrivateSubnetA=$PRIV_A \
    PrivateSubnetB=$PRIV_B \
    VpcCidr=$VPC_CIDR \
    TaskExecutionRoleArn=$TASK_EXEC_ROLE \
  --capabilities CAPABILITY_NAMED_IAM \
  --region $REGION \
  --no-fail-on-empty-changeset

echo "  Waiting for stack to complete..."
aws cloudformation wait stack-create-complete --stack-name $STACK_AGENT --region $REGION 2>/dev/null || true

AGENT_DNS=$(aws cloudformation describe-stacks \
  --stack-name $STACK_AGENT --region $REGION \
  --query 'Stacks[0].Outputs[?OutputKey==`AgentALBDNS`].OutputValue' --output text)

# === DONE ===
echo ""
echo "========================================="
echo "  DEPLOYMENT COMPLETE"
echo "========================================="
echo ""
echo "  Classifier (internal):"
echo "    Health:  https://$CLASSIFIER_DNS/health"
echo "    Route:   https://$CLASSIFIER_DNS/route"
echo "    Metrics: https://$CLASSIFIER_DNS/metrics"
echo ""
echo "  Agent (client-facing):"
echo "    Health:  https://$AGENT_DNS/health"
echo "    Chat:    https://$AGENT_DNS/chat"
echo ""
echo "  Region:  $REGION"
echo "  Account: $ACCOUNT_ID"
echo ""
echo "  Test:"
echo "    curl -k https://$AGENT_DNS/health"
echo "    curl -k -X POST https://$AGENT_DNS/chat -H 'Content-Type: application/json' -d '{\"prompt\": \"What is repo rate\"}'"
echo ""
echo "========================================="
