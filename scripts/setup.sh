#!/usr/bin/env bash
# ============================================================================
# One-command setup: verify the llama.cpp binaries, download the models, and
# install the router dependencies (Magika -> file/code detection).
#
#   ./ai setup              binaries + default model + router deps
#   ./ai setup --all        + lite and ctf models
#   ./ai setup --no-router  skip the router venv
#   ./ai setup --ocr        + LiteParse + OCRia-nano (opt-in, needs network)
#
# Nothing is versioned: models go to $MODELS_DIR (outside the repo).
# ============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$REPO_DIR/scripts/lib.sh"

usage() {
  cat <<'EOF'
usage: ./ai setup [--all] [--no-router] [--ocr]

  (no flags)    llama-server check + default model + router deps
  --all         also download base (9B) and ctf models
  --no-router   skip the router venv
  --ocr         also install the optional document OCR backend
                (LiteParse + OCRia-nano; off by default, needs network)
EOF
}

ALL=0
ROUTER=1
OCR=0
for arg in "$@"; do
  case "$arg" in
    -h|--help)    usage; exit 0 ;;
    --all)        ALL=1 ;;
    --no-router)  ROUTER=0 ;;
    --ocr)        OCR=1 ;;
    *)            echo "unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

# --- 1. llama.cpp binaries ---------------------------------------------------
if ! llama_bin llama-server "${LLAMA_SERVER_BIN:-llama-server}" >/dev/null 2>&1; then
  echo "== llama-server not found."
  echo "   Build/install it first:  ./scripts/install.sh"
  echo "   (or symlink a prebuilt llama-server into ~/.local/bin)"
  exit 1
fi
echo "== llama-server: $(llama_bin llama-server "${LLAMA_SERVER_BIN:-llama-server}")"

# --- 2. models ---------------------------------------------------------------
if [ "$ALL" = "1" ]; then
  "$REPO_DIR/scripts/download-models.sh" --all
else
  "$REPO_DIR/scripts/download-models.sh" "$DEFAULT_ROLE"
fi

# --- 3. router dependencies (Magika: file / code detection) ------------------
if [ "$ROUTER" = "1" ]; then
  if [ -x "$REPO_DIR/.venv/bin/python" ]; then
    echo "== router venv already present: $REPO_DIR/.venv"
  else
    echo "== installing router deps (Magika) into $REPO_DIR/.venv"
    "$REPO_DIR/ai" router-install
  fi
fi

# --- 4. optional OCR backend (LiteParse + OCRia-nano) ------------------------
# Opt-in: ./ai setup --ocr. Never runs by default (no extra download/network).
if [ "$OCR" = "1" ]; then
  if [ ! -x "$REPO_DIR/.venv/bin/python" ]; then
    echo "== creating venv for OCR: $REPO_DIR/.venv"
    python3 -m venv "$REPO_DIR/.venv"
    "$REPO_DIR/.venv/bin/pip" install --upgrade pip
  fi
  echo "== installing OCR deps (LiteParse + OCRia-nano) into $REPO_DIR/.venv"
  "$REPO_DIR/.venv/bin/pip" install liteparse
  LIT="${LIT_BIN:-$REPO_DIR/.venv/bin/lit}"
  [ -x "$LIT" ] || { echo "lit binary not found after install: $LIT" >&2; exit 1; }
  "$LIT" models pull ocria-nano
fi

echo
echo "Setup complete. Next:"
echo "  ./ai start          # start the default model + router"
echo "  ./ai chat           # start + open the web UI"
echo "  ./ai                # terminal agent in the current folder"
echo "  ./ai status         # model + router + RAM"
