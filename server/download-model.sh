#!/bin/bash
# Download model weights and tokenizer from HuggingFace
# Usage: ./download-model.sh
# Files saved to: server/ directory (same folder as Dockerfile)

set -e

REPO_ID="deycoding/deycoding-compliance-classifier-router"
MODEL_FILE="deycoding.compliance-classifier-in-1-0.pt"
TOKENIZER_FILE="deycoding.compliance-classifier-in-1-0.json"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "Downloading model from HuggingFace: $REPO_ID"
echo ""

# Check if files already exist
if [ -f "$SCRIPT_DIR/$MODEL_FILE" ] && [ -f "$SCRIPT_DIR/$TOKENIZER_FILE" ]; then
  echo "Files already exist:"
  echo "  $MODEL_FILE ($(du -h "$SCRIPT_DIR/$MODEL_FILE" | cut -f1))"
  echo "  $TOKENIZER_FILE ($(du -h "$SCRIPT_DIR/$TOKENIZER_FILE" | cut -f1))"
  echo "Skipping download. Delete files to re-download."
  exit 0
fi

# Download using huggingface-cli
if command -v hf &> /dev/null; then
  echo "Using hf CLI..."
  hf download $REPO_ID $MODEL_FILE --local-dir "$SCRIPT_DIR"
  hf download $REPO_ID $TOKENIZER_FILE --local-dir "$SCRIPT_DIR"
elif command -v huggingface-cli &> /dev/null; then
  echo "Using huggingface-cli..."
  huggingface-cli download $REPO_ID $MODEL_FILE --local-dir "$SCRIPT_DIR"
  huggingface-cli download $REPO_ID $TOKENIZER_FILE --local-dir "$SCRIPT_DIR"
else
  echo "ERROR: huggingface CLI not found. Install with: pip install huggingface_hub"
  exit 1
fi

echo ""
echo "Downloaded:"
echo "  $SCRIPT_DIR/$MODEL_FILE ($(du -h "$SCRIPT_DIR/$MODEL_FILE" | cut -f1))"
echo "  $SCRIPT_DIR/$TOKENIZER_FILE ($(du -h "$SCRIPT_DIR/$TOKENIZER_FILE" | cut -f1))"
echo ""
echo "Ready for docker build."
