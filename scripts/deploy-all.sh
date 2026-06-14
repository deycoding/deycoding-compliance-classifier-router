#!/bin/bash
# Deploy all - runs 01→02→03→04 sequentially, stops on first failure
# Usage: ./scripts/deploy-all.sh --region <aws-region>

set -e

REGION="ap-south-1"
while [[ "$#" -gt 0 ]]; do
  case $1 in --region) REGION="$2"; shift ;; *) echo "Unknown: $1"; exit 1 ;; esac
  shift
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "========================================="
echo "  Full Deployment — region: $REGION"
echo "========================================="
echo ""

"$SCRIPT_DIR/01-download-and-setup.sh" --region $REGION
echo ""
"$SCRIPT_DIR/02-build-and-push.sh" --region $REGION
echo ""
"$SCRIPT_DIR/03-deploy-classifier.sh" --region $REGION
echo ""
"$SCRIPT_DIR/04-deploy-services.sh" --region $REGION
