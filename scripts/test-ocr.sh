#!/usr/bin/env bash
# ============================================================================
# Verify the document -> OCR -> RAG -> kb_search path on real hardware.
#
# Needs .venv with LiteParse + OCRia-nano (one-time, opt-in, needs network):
#   ./ai setup --ocr
#
#   scripts/test-ocr.sh
#
# Parses the fixtures in tests/fixtures/ocr/ into services/rag/docs/, rebuilds
# the FTS5 index, and asserts each unique marker is found by kb_search.
# Prints the peak RSS of the parse step and exits non-zero on any failure.
# Re-running is safe: parse overwrites its .md files, rag-index rebuilds.
# ============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$REPO_DIR/scripts/lib.sh"
cd "$REPO_DIR"
export PYTHONPATH="$REPO_DIR${PYTHONPATH:+:$PYTHONPATH}"

PY="$(router_python)"
FIXTURE_DIR="$REPO_DIR/tests/fixtures/ocr"
DOCS_DIR="$REPO_DIR/services/rag/docs"
LIT="${LIT_BIN:-$REPO_DIR/.venv/bin/lit}"

die() { echo "FAIL: $*" >&2; exit 1; }

[ -x "$LIT" ] || die "liteparse not installed at $LIT; run ./ai setup --ocr"
[ -d "$FIXTURE_DIR" ] || die "missing fixtures: $FIXTURE_DIR"
mkdir -p "$DOCS_DIR"

# fixture file -> marker, from the same source of truth used by the tests
mapfile -t FIXTURES < <(
  "$PY" -c 'from services.rag.verify import FIXTURE_MARKERS as m
for name, marker in m.items():
    print(f"{name}\t{marker}")'
)
[ "${#FIXTURES[@]}" -gt 0 ] || die "no fixtures declared in services/rag/verify.py"

# --- 1. parse: image table + native-text document, measure peak RSS ----------
TIME_LOG="$(mktemp "${TMPDIR:-/tmp}/test-ocr-rss.XXXXXX")"
trap 'rm -f "$TIME_LOG"' EXIT

echo "== parse fixtures ($FIXTURE_DIR)"
if [ -x /usr/bin/time ]; then
  /usr/bin/time -v "$REPO_DIR/ai" parse "$FIXTURE_DIR" 2>"$TIME_LOG"
else
  echo "warning: /usr/bin/time not found; measuring peak RSS with getrusage" >&2
  "$PY" - "$REPO_DIR/ai" "$FIXTURE_DIR" >"$TIME_LOG" <<'PY'
import resource
import subprocess
import sys

proc = subprocess.run([sys.argv[1], "parse", sys.argv[2]], check=False)
peak = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
print(f"Maximum resident set size (kbytes): {peak}")
raise SystemExit(proc.returncode)
PY
fi

RSS_KB="$("$PY" - "$TIME_LOG" <<'PY'
import sys

from services.rag.verify import max_rss_kb

with open(sys.argv[1], encoding="utf-8", errors="replace") as fh:
    print(max_rss_kb(fh.read()) or "")
PY
)"
if [ -n "$RSS_KB" ]; then
  echo "peak RSS (parse): $RSS_KB KiB"
else
  echo "peak RSS (parse): unavailable"
fi

# parse-docs.sh reports per-file failures but still exits 0: check the output.
for row in "${FIXTURES[@]}"; do
  name="${row%%$'\t'*}"
  base="${name%.*}"
  [ -s "$DOCS_DIR/$base.md" ] || die "parse did not produce $DOCS_DIR/$base.md"
  echo "  ok parsed $name -> $base.md"
done

# --- 2. reindex the FTS5 knowledge base --------------------------------------
echo "== rebuild the knowledge base"
"$REPO_DIR/ai" rag-index

# --- 3. search each unique marker --------------------------------------------
echo "== kb_search markers"
for row in "${FIXTURES[@]}"; do
  name="${row%%$'\t'*}"
  marker="${row#*$'\t'}"
  base="${name%.*}"
  "$PY" - "$base.md" "$marker" <<'PY'
import sys

from services.rag.kb import search
from services.rag.verify import find_marker

expected, marker = sys.argv[1], sys.argv[2]
hit = find_marker(search(marker, k=5), marker)
if hit is None:
    print(f"FAIL: kb_search found no hit for {marker}", file=sys.stderr)
    raise SystemExit(1)
if not hit["file"].endswith(expected):
    print(f"FAIL: marker {marker} came from {hit['file']}, expected {expected}",
          file=sys.stderr)
    raise SystemExit(1)
print(f"  ok {marker} -> {hit['file']}")
PY
done

echo "== OCR verification passed"
