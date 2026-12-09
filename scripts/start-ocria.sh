#!/usr/bin/env bash
# ============================================================================
# Start OCRia-1 (handwriting vision model) in llama-server, NOT via roles.conf.
#
# Called only by scripts/parse-handwriting.sh during a swap; stop it with the
# normal ./ai stop (same pid file) or scripts/parse-handwriting.sh's cleanup.
# Q8_0 weights + f16 mmproj from `./ai download ocria` (~5.8 GB total).
#
#   scripts/start-ocria.sh
# ============================================================================
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir -p "$RUNTIME_DIR"

MODEL_PATH="$MODELS_DIR/$OCRIA_MODEL"
MMPROJ_PATH="$MODELS_DIR/$OCRIA_MMPROJ"
[ -f "$MODEL_PATH" ] || {
  echo "handwriting model not found: $MODEL_PATH" >&2
  echo "  run ./ai download ocria" >&2
  exit 1
}
[ -f "$MMPROJ_PATH" ] || {
  echo "handwriting mmproj not found: $MMPROJ_PATH" >&2
  echo "  run ./ai download ocria" >&2
  exit 1
}

if pid_alive "$LLAMA_PID_FILE" llama-server; then
  echo "llama-server already running (pid $(cat "$LLAMA_PID_FILE")): stop it first." >&2
  exit 1
fi

LLAMA_SERVER="$(llama_bin llama-server "${LLAMA_SERVER_BIN:-llama-server}")" \
  || { echo "llama-server not found. Install it: ./scripts/install.sh" >&2; exit 1; }

API_KEY_ARGS=()
[ -n "${LLAMA_API_KEY:-}" ] && API_KEY_ARGS=(--api-key "$LLAMA_API_KEY")
THREADS_OCRIA="${THREADS_OCRIA:-${THREADS:-4}}"

echo "== starting OCRia-1 ($OCRIA_ALIAS) on http://127.0.0.1:$LLAMA_PORT (internal)"
echo "   model:  $OCRIA_MODEL ($(du -h "$MODEL_PATH" | cut -f1)) + $OCRIA_MMPROJ ($(du -h "$MMPROJ_PATH" | cut -f1))"
echo "   ctx:    $OCRIA_CTX   threads: $THREADS_OCRIA   reasoning: off   flash-attn: on   slots: 1"

nohup "$LLAMA_SERVER" \
  --model "$MODEL_PATH" \
  --mmproj "$MMPROJ_PATH" \
  --alias "$OCRIA_ALIAS" \
  --host 127.0.0.1 \
  --port "$LLAMA_PORT" \
  --ctx-size "$OCRIA_CTX" \
  --threads "$THREADS_OCRIA" \
  --jinja \
  --reasoning off \
  -fa on \
  --parallel 1 \
  --cache-ram "${LLAMA_CACHE_RAM:-1024}" \
  "${API_KEY_ARGS[@]}" \
  >"$OCRIA_LOG_FILE" 2>&1 &
echo $! > "$LLAMA_PID_FILE"
echo "   pid:    $(cat "$LLAMA_PID_FILE")  log: $OCRIA_LOG_FILE"
