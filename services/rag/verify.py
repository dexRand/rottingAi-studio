"""Helpers for the OCR verification harness (scripts/test-ocr.sh).

Pure stdlib only: importing this module must never pull in liteparse or the
OCR model, so the helpers stay unit-testable without network or models.
"""
from __future__ import annotations

import re

# fixture file -> unique marker that must come back from kb_search
FIXTURE_MARKERS: dict[str, str] = {
    "ocr-table.png": "ZQ7394FERRET",
    "native-text.docx": "XK4268OTTER",
}

_RSS_RE = re.compile(r"Maximum resident set size \(kbytes\):\s*(\d+)")


def max_rss_kb(time_output: str) -> int | None:
    """Return peak RSS in KiB from GNU ``time -v`` output, or None if absent."""
    match = _RSS_RE.search(time_output or "")
    return int(match.group(1)) if match else None


def find_marker(hits: list[dict], marker: str) -> dict | None:
    """Return the first kb_search hit whose title or body contains ``marker``."""
    for hit in hits:
        if marker in f"{hit.get('title', '')}\n{hit.get('body', '')}":
            return hit
    return None
