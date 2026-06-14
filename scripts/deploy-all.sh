#!/bin/bash
# Deploy all - runs 01→02→03→04 sequentially, stops on first failure
# Usage: ./scripts/deploy-all.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT_DIR/config.env"

echo "========================================="
echo "  Full Deployment"
echo "  Region: $REGION | Prefix: $PROJECT_PREFIX"
echo "========================================="
echo ""

"$SCRIPT_DIR/01-download-and-setup.sh"
echo ""
"$SCRIPT_DIR/02-build-and-push.sh"
echo ""
"$SCRIPT_DIR/03-deploy-classifier.sh"
echo ""
"$SCRIPT_DIR/04-deploy-services.sh"
