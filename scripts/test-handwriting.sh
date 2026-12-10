#!/usr/bin/env bash
# ============================================================================
# Verify the handwritten OCR path on real hardware (OCRia-1 swap).
#
# Needs:
#   ./ai download ocria        (OCRia-1 Q8_0 + mmproj, ~5.8 GB)
#   llama.cpp >= 33aeb17       (qwen3.5 merged SSM tensors)
#   a few GB of free RAM (peak ~7.2 GB at 32K context)
#
#   scripts/test-handwriting.sh [file]
#
# Default fixture: tests/fixtures/ocr/handwriting-letter-1853.png.
# Prints elapsed time and peak RSS (VmHWM of the OCRia-1 process).
# ============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$REPO_DIR/scripts/lib.sh"
cd "$REPO_DIR"
export PYTHONPATH="$REPO_DIR${PYTHONPATH:+:$PYTHONPATH}"

PY="$(router_python)"
DEFAULT_FIXTURE="$REPO_DIR/tests/fixtures/ocr/handwriting-letter-1853.png"
FIXTURE="${1:-$DEFAULT_FIXTURE}"
OUT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/test-handwriting.XXXXXX")"
export HANDWRITING_STATE_DIR="$OUT_DIR/state"
trap 'rm -rf "$OUT_DIR"' EXIT

die() { echo "FAIL: $*" >&2; exit 1; }

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  echo "usage: scripts/test-handwriting.sh [file]"
  echo "  default: tests/fixtures/ocr/handwriting-letter-1853.png"
  echo "  needs:   ./ai download ocria + llama.cpp >= 33aeb17"
  exit 0
fi

[ -f "$FIXTURE" ] || die "missing fixture: $FIXTURE"
[ -f "$MODELS_DIR/$OCRIA_MODEL" ] || die "missing $MODELS_DIR/$OCRIA_MODEL; run ./ai download ocria"
[ -f "$MODELS_DIR/$OCRIA_MMPROJ" ] || die "missing $MODELS_DIR/$OCRIA_MMPROJ; run ./ai download ocria"

echo "== transcribe $FIXTURE"
"$PY" - "$REPO_DIR/ai" "$FIXTURE" "$OUT_DIR" "$LLAMA_PID_FILE" <<'PY'
import re
import subprocess
import sys
import threading
import time

ai, fixture, out_dir, pid_file = sys.argv[1:5]
proc = subprocess.Popen([ai, "parse", fixture, "--handwriting", "--out", out_dir])
peak = 0
stop = False


def poll() -> None:
    global peak
    while not stop:
        try:
            pid = int(open(pid_file, encoding="utf-8").read().strip())
            cmdline = (
                open(f"/proc/{pid}/cmdline", "rb")
                .read()
                .replace(b"\0", b" ")
                .decode("utf-8", "replace")
            )
            if "OCRia-1" in cmdline or "ocria-1" in cmdline:
                status = open(f"/proc/{pid}/status", encoding="utf-8").read()
                match = re.search(r"VmHWM:\s+(\d+)", status)
                if match:
                    peak = max(peak, int(match.group(1)))
        except (OSError, ValueError, AttributeError):
            pass
        time.sleep(0.5)


thread = threading.Thread(target=poll, daemon=True)
thread.start()
start = time.time()
rc = proc.wait()
elapsed = time.time() - start
stop = True
thread.join(timeout=2)
peak_txt = f"{peak / 1024:.0f} MiB" if peak else "unavailable"
print(f"elapsed {elapsed:.1f}s  peak RSS {peak_txt} (VmHWM)")
raise SystemExit(rc)
PY

md="$OUT_DIR/$(basename "${FIXTURE%.*}").md"
[ -s "$md" ] || die "no output at $md"
echo "== output: $md"
head -20 "$md"

if "$PY" - "$md" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read().lstrip()
raise SystemExit(0 if text.startswith("```") else 1)
PY
then
  echo "warning: output starts with a code fence" >&2
fi

# Marker check only makes sense for the bundled 1853 letter. OCR is not exact
# on 19th-century cursive, so require at least two distinctive words.
if [ "$FIXTURE" = "$DEFAULT_FIXTURE" ]; then
  "$PY" - "$md" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read().lower()
markers = ["turbina", "genova", "gandolfo", "1853"]
found = [marker for marker in markers if marker in text]
if len(found) < 2:
    print(f"FAIL: expected >=2 of {markers}, found {found}", file=sys.stderr)
    raise SystemExit(1)
print("markers:", ", ".join(found))
PY
else
  echo "custom fixture: skipping the marker check"
fi

echo "== handwriting verification passed"
