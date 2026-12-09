#!/usr/bin/env bash
# ============================================================================
# Parse documents (PDF/DOCX/XLSX/PPTX/images) to Markdown — LOCAL, no network.
# Backend: LiteParse + OCRia-nano-1 (ONNX on CPU). Reconstructs tables; charts
# stay as images (nano has no chart model).
#
#   ./ai parse <file|folder>          → writes <name>.md into services/rag/docs/
#   ./ai parse <file|folder> --out DIR
#   ./ai parse <file|folder> --handwriting   → opt-in OCRia-1 swap (handwriting)
# ============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIT="${LIT_BIN:-$REPO_DIR/.venv/bin/lit}"
OUT="$REPO_DIR/services/rag/docs"

# Handwriting is an opt-in exception with its own backend and model swap; the
# printed path below (LiteParse + OCRia-nano) stays unchanged.
# Flags are parsed in any position, so `--out DIR` and `--handwriting` work
# whether they come before or after the file.
hw=0
pos=()
while [ $# -gt 0 ]; do
  case "$1" in
    --handwriting) hw=1; shift ;;
    --out) OUT="${2:?--out needs a directory}"; shift 2 ;;
    *) pos+=("$1"); shift ;;
  esac
done
src="${pos[0]:-}"
if [ "${#pos[@]}" -gt 1 ]; then
  echo "usage: ./ai parse <file|folder> [--out DIR] [--handwriting]" >&2
  exit 2
fi

if [ "$hw" = 1 ]; then
  [ -n "$src" ] || { echo "usage: ./ai parse <file|folder> --handwriting [--out DIR]" >&2; exit 2; }
  exec "$REPO_DIR/scripts/parse-handwriting.sh" "$src" --out "$OUT"
fi

[ -n "$src" ] || { echo "usage: ./ai parse <file|folder> [--out DIR]" >&2; exit 2; }

[ -x "$LIT" ] || {
  echo "liteparse non installato. Installa con:" >&2
  echo "  ./.venv/bin/pip install liteparse" >&2
  echo "  ./.venv/bin/lit models pull ocria-nano" >&2
  exit 1
}
[ -e "$src" ] || { echo "not found: $src" >&2; exit 1; }

mkdir -p "$OUT"

parse_one() {
  local f="$1" base
  base="$(basename "${f%.*}")"
  if "$LIT" parse "$f" --format markdown > "$OUT/$base.md" 2>/dev/null; then
    echo "  ✓ $base.md"
  else
    echo "  ✗ $f (parse failed)" >&2
  fi
}

n=0
if [ -d "$src" ]; then
  for f in "$src"/*; do
    [ -f "$f" ] || continue
    case "${f,,}" in
      *.pdf|*.docx|*.xlsx|*.pptx|*.png|*.jpg|*.jpeg|*.tiff|*.webp|*.bmp)
        parse_one "$f"; n=$((n+1)) ;;
    esac
  done
else
  parse_one "$src"; n=$((n+1))
fi

echo "parsed $n documenti → $OUT"
