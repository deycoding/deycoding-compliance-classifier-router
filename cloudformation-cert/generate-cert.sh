#!/bin/bash
# Generate self-signed certificate and import to ACM
# Usage: ./generate-cert.sh [region]
# Output: Prints ACM certificate ARN

set -e

REGION=${1:-ap-south-1}
DOMAIN="compliance-router.internal"
CERT_DIR="/tmp/compliance-cert"

mkdir -p $CERT_DIR

echo "Generating self-signed certificate for: $DOMAIN"
echo "Region: $REGION"
echo ""

# Generate certificate (valid 365 days)
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout $CERT_DIR/key.pem \
  -out $CERT_DIR/cert.pem \
  -subj "/CN=$DOMAIN" 2>/dev/null

echo "Certificate generated:"
echo "  Cert: $CERT_DIR/cert.pem"
echo "  Key:  $CERT_DIR/key.pem"
echo ""

# Import to ACM
echo "Importing to ACM..."
CERT_ARN=$(aws acm import-certificate \
  --certificate fileb://$CERT_DIR/cert.pem \
  --private-key fileb://$CERT_DIR/key.pem \
  --region $REGION \
  --query 'CertificateArn' \
  --output text)

echo ""
echo "========================================="
echo "  Certificate imported successfully"
echo "========================================="
echo "  ARN: $CERT_ARN"
echo "  Region: $REGION"
echo "  Domain: $DOMAIN"
echo "  Expires: $(date -v+365d '+%Y-%m-%d' 2>/dev/null || date -d '+365 days' '+%Y-%m-%d' 2>/dev/null || echo '365 days from now')"
echo "========================================="
echo ""
echo "Use this ARN in CloudFormation:"
echo "  --parameters ParameterKey=CertificateArn,ParameterValue=$CERT_ARN"

# Cleanup
rm -f $CERT_DIR/key.pem $CERT_DIR/cert.pem
rmdir $CERT_DIR 2>/dev/null || true
