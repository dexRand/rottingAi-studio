#!/usr/bin/env bash
# ============================================================================
# Download the GGUF models (never versioned). Run from anywhere.
#   ./scripts/download-models.sh [--all | <role>]
#
# Roles: base (default, always on), lite (smaller alternative), ctf (rare)
#        ocria (handwriting: OCRia-1 Q8_0 + mmproj, explicit target only)
# Uses `huggingface-cli` when available (verifies LFS integrity); otherwise
# aria2c (parallel connections) or curl/wget with resume support.
# ============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -f "$REPO_DIR/.env" ] && source "$REPO_DIR/.env"
MODELS_DIR="${MODELS_DIR:-$HOME/local-ai/models}"
mkdir -p "$MODELS_DIR"

# repo -> filename  (verified against Hugging Face on 2026-11-20)
declare -A SPECS=(
  ["base"]="unsloth/Qwen3.5-9B-GGUF|Qwen3.5-9B-Q4_K_M.gguf"
  ["lite"]="unsloth/Qwen3.5-4B-GGUF|Qwen3.5-4B-Q4_K_M.gguf"
  ["ctf"]="bartowski/WhiteRabbitNeo-2.5-Qwen-2.5-Coder-7B-GGUF|WhiteRabbitNeo-2.5-Qwen-2.5-Coder-7B-Q4_K_M.gguf"
)

# Handwriting OCRia-1: Q8_0 weights + f16 mmproj, TWO files. Explicit target
# only (rare, ~5.9 GB), deliberately NOT part of --all. Used by
# `./ai parse --handwriting` (not a roles.conf role).
OCRIA_FILES=(
  "llamaindex/OCRia-1-GGUF|OCRia-1-Q8_0.gguf"
  "llamaindex/OCRia-1-GGUF|mmproj-OCRia-1-f16.gguf"
)

wanted="${1:-base}"

download_one() {
  local role="$1" repo="$2" file="$3"
  local target="$MODELS_DIR/$file"
  if [ -f "$target" ]; then
    echo "== $role: already present ($target) — skip"
    return 0
  fi
  echo "== $role: downloading $repo/$file"
  if command -v huggingface-cli >/dev/null 2>&1; then
    huggingface-cli download "$repo" "$file" --local-dir "$MODELS_DIR"
  else
    local url="https://huggingface.co/$repo/resolve/main/$file"
    if command -v aria2c >/dev/null 2>&1; then
      # Split the transfer across connections; -c resumes a partial file.
      aria2c -c -x 16 -s 16 -k 1M --file-allocation=none \
        -d "$MODELS_DIR" -o "$file" "$url"
    elif command -v curl >/dev/null 2>&1; then
      curl -L -C - -o "$target" "$url"
    elif command -v wget >/dev/null 2>&1; then
      wget -c -O "$target" "$url"
    else
      echo "error: need huggingface-cli, aria2c, curl or wget" >&2
      return 1
    fi
  fi
}

run() {
  if [ "$wanted" = "ocria" ]; then
    for spec in "${OCRIA_FILES[@]}"; do
      IFS='|' read -r repo file <<<"$spec"
      download_one "ocria" "$repo" "$file"
    done
  else
    for role in "${!SPECS[@]}"; do
      IFS='|' read -r repo file <<<"${SPECS[$role]}"
      [ "$wanted" = "--all" ] || [ "$wanted" = "$role" ] || continue
      download_one "$role" "$repo" "$file"
    done
  fi
  echo
  echo "Done. Integrity note:"
  echo "  - huggingface-cli verifies LFS hashes automatically."
  echo "  - To pin exact hashes, run: sha256sum $MODELS_DIR/*.gguf > $MODELS_DIR/SHA256SUMS"
  echo "    then re-verify any time with: cd $MODELS_DIR && sha256sum -c SHA256SUMS"
}

if [ "$wanted" != "--all" ] && [ "$wanted" != "ocria" ] && [ -z "${SPECS[$wanted]:-}" ]; then
  echo "usage: $0 [--all | base | lite | ctf | ocria]" >&2
  exit 2
fi

run
