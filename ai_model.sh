#!/usr/bin/env bash

set -euo pipefail

# Fetch model list from Ollama library API
MODEL_JSON=$(curl -s https://ollama.com/library)

# Extract model names with size < 3B
# Note: This assumes the API returns a "parameter_size" field like "1.8B", "7B", etc.
MODELS=$(echo "$MODEL_JSON" | jq -r '
  .models[]
  | select(.parameter_size != null)
  | select(
      (.parameter_size | sub("B"; "") | tonumber) < 3
    )
  | .name
')

# Pull each model
for model in $MODELS; do
  echo "Pulling $model..."
  ollama pull "$model"
done

echo "Done."




#!/usr/bin/env bash

set -euo pipefail

# Number of models to scan (increase if needed)
LIMIT=200

echo "Fetching model list from Hugging Face..."

MODEL_LIST=$(curl -s "https://huggingface.co/api/models?limit=$LIMIT")

# Filter models with names suggesting <3B params
MODELS=$(echo "$MODEL_LIST" | jq -r '
  .[]
  | select(.pipeline_tag == "text-generation")
  | select(
      (.id | test("(^|[-_])(0\\.?[0-9]+b|1\\.?[0-9]*b|2\\.?[0-9]*b|tiny|mini|small)"; "i"))
    )
  | .id
')

echo "Models to download:"
echo "$MODELS"

# Clone each model repo
for model in $MODELS; do
  echo "Cloning $model..."
  git lfs install
  git clone https://huggingface.co/$model || echo "Failed: $model"
done

echo "Done."
