#!/usr/bin/env bash
# ============================================================================
# Handwriting OCR — OPT-IN exception to the printed-document path.
#
#   ./ai parse <file|folder> --handwriting [--out DIR]
#
# Swaps the running model for OCRia-1 (vision model, Q8_0 + mmproj) in
# llama-server, transcribes one page/image per request at 300 DPI, then
# restores the role that was running before (or leaves the stack stopped).
# The printed path (`./ai parse` without the flag) is unchanged: LiteParse +
# OCRia-nano, no model swap.
#
# Requires: `./ai download ocria` (~5.9 GB), poppler-utils (pdftoppm) for PDFs,
# Pillow for non-PNG images.
# ============================================================================
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export PYTHONPATH="$REPO_DIR${PYTHONPATH:+:$PYTHONPATH}"
PY="$(router_python)"

OUT="$REPO_DIR/services/rag/docs"
pos=()
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="${2:?--out needs a directory}"; shift 2 ;;
    *) pos+=("$1"); shift ;;
  esac
done
src="${pos[0]:-}"
if [ "${#pos[@]}" -gt 1 ]; then
  echo "usage: ./ai parse <file|folder> --handwriting [--out DIR]" >&2
  exit 2
fi
[ -n "$src" ] || { echo "usage: ./ai parse <file|folder> --handwriting [--out DIR]" >&2; exit 2; }

[ -e "$src" ] || { echo "not found: $src" >&2; exit 1; }
mkdir -p "$OUT"

# Fail before stopping the running model if the OCRia bundle is missing.
# start-ocria.sh checks this too, but by then stop.sh has already unloaded the
# current model (minutes on CPU, KV cache lost for nothing).
[ -f "$MODELS_DIR/$OCRIA_MODEL" ] || {
  echo "handwriting model not found: $MODELS_DIR/$OCRIA_MODEL" >&2
  echo "  run ./ai download ocria" >&2
  exit 1
}
[ -f "$MODELS_DIR/$OCRIA_MMPROJ" ] || {
  echo "handwriting mmproj not found: $MODELS_DIR/$OCRIA_MMPROJ" >&2
  echo "  run ./ai download ocria" >&2
  exit 1
}

# lib.sh sources roles.conf/.env but those assignments are not exported: pass
# the alias map and port to the Python helpers explicitly.
export BASE_ALIAS="${BASE_ALIAS:-}" LITE_ALIAS="${LITE_ALIAS:-}" CTF_ALIAS="${CTF_ALIAS:-}"
export LLAMA_PORT="${LLAMA_PORT:-8081}" LLAMA_API_KEY="${LLAMA_API_KEY:-}"

# --- remember what to restore before stopping anything -----------------------
prev_role=""
if pid_alive "$LLAMA_PID_FILE" llama-server; then
  prev_pid="$(cat "$LLAMA_PID_FILE")"
  prev_cmd="$(tr '\0' ' ' < "/proc/$prev_pid/cmdline" 2>/dev/null || true)"
  prev_role="$("$PY" -m services.handwriting role "$prev_cmd" 2>/dev/null || true)"
  [ -n "$prev_role" ] || echo "warning: running model is not a known role; it will not be restored" >&2
fi

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/handwriting.XXXXXX")"
cleanup() {
  local status=$?
  trap - EXIT INT TERM
  if pid_alive "$LLAMA_PID_FILE" llama-server; then
    stop_pid "$LLAMA_PID_FILE" llama-server "ocria" >/dev/null 2>&1 || true
  fi
  if [ -n "$prev_role" ]; then
    echo "== restoring previous model ($prev_role)"
    "$REPO_DIR/scripts/start.sh" "$prev_role" >/dev/null 2>&1 \
      || echo "warning: could not restore $prev_role; run ./ai start $prev_role" >&2
  else
    echo "== no model was running before: stack left stopped"
  fi
  rm -rf "$tmpdir"
  exit "$status"
}
trap cleanup EXIT INT TERM

# --- swap: unload the current stack, load OCRia-1 alone ----------------------
echo "== stopping the current stack (one big model at a time)"
"$REPO_DIR/scripts/stop.sh" >/dev/null 2>&1 || true
# SIGTERM is async: wait until the old llama-server releases the port.
for _ in $(seq 1 20); do
  ss -ltn 2>/dev/null | grep -q ":$LLAMA_PORT " || break
  sleep 0.25
done

"$REPO_DIR/scripts/start-ocria.sh"

echo "== waiting for OCRia-1 to load (model ~5.9 GB, can take a while)"
ready=0
for _ in $(seq 1 "${HANDWRITING_READY_TIMEOUT:-600}"); do
  if ! pid_alive "$LLAMA_PID_FILE" llama-server; then
    echo "OCRia-1 exited before becoming ready: $OCRIA_LOG_FILE" >&2
    tail -20 "$OCRIA_LOG_FILE" >&2 || true
    exit 1
  fi
  health=(curl -fsS --max-time 2)
  [ -n "${LLAMA_API_KEY:-}" ] && health+=(-H "Authorization: Bearer $LLAMA_API_KEY")
  if "${health[@]}" "http://127.0.0.1:$LLAMA_PORT/health" >/dev/null 2>&1; then
    ready=1; break
  fi
  sleep 1
done
[ "$ready" = 1 ] || {
  echo "OCRia-1 did not become ready; see $OCRIA_LOG_FILE" >&2
  tail -20 "$OCRIA_LOG_FILE" >&2 || true
  exit 1
}

# --- one page/image per request, 300 DPI, collect Markdown -------------------
parse_one() {
  local f="$1" base work page_list out ok page
  base="$(basename "${f%.*}")"
  work="$tmpdir/$base"
  mkdir -p "$work"
  page_list="$work/pages"
  if ! "$PY" -m services.handwriting render "$f" "$work" >"$page_list"; then
    echo "  ✗ $f (render failed)" >&2
    return
  fi
  # shellcheck disable=SC2034  # pages is filled by mapfile
  mapfile -t pages < "$page_list"
  if [ "${#pages[@]}" -eq 0 ]; then
    echo "  ✗ $f (no pages rendered)" >&2
    return
  fi
  out="$OUT/$base.md"
  : > "$out"
  ok=1
  for page in "${pages[@]}"; do
    if ! "$PY" -m services.handwriting transcribe "$page" >>"$out"; then
      echo "  ✗ $f (transcribe failed on $(basename "$page"))" >&2
      ok=0
      break
    fi
  done
  if [ "$ok" = 1 ]; then
    echo "  ✓ $base.md"
    n=$((n+1))
  else
    rm -f "$out"
  fi
}

n=0
if [ -d "$src" ]; then
  for f in "$src"/*; do
    [ -f "$f" ] || continue
    case "${f,,}" in
      *.pdf|*.png|*.jpg|*.jpeg|*.tiff|*.tif|*.webp|*.bmp)
        parse_one "$f" ;;
    esac
  done
else
  parse_one "$src"
fi

echo "parsed $n documenti → $OUT (handwriting)"
