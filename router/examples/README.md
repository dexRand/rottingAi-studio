# Router examples

- `smoke.jsonl` — **illustrative**: hand-written cases matching the keyword
  rules. Its score is not independent evidence (same hand writes rules and
  cases), so it only guards against regressions.
- `real.jsonl` — **real user prompts**, the eval that matters. All categories
  come from actual usage: CTF challenges, project/code requests, and Linux /
  Proxmox / homelab operations. `tests/test_examples.py` keeps at least 5
  prompts per routable category and validates every add-on label.

Run: `./ai route-eval router/examples/real.jsonl -v`

Measured 2026-12-09 on 30 real prompts with the default `keywords` backend:
category 19/30 (63%), add-ons 19/30 (63%). Coding prompts are the weak spot
(frontend bugs and feature requests rarely contain a code keyword). The
`tfidf` baseline trained on `smoke.jsonl` only scores 8/30 (27%); trained on
`smoke.jsonl + real.jsonl` its 5-fold CV is 0.61 (± 0.24). Neither beats
`keywords` reliably yet — more real prompts are needed before changing the
default backend.
