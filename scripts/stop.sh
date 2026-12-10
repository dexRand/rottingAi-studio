#!/usr/bin/env bash
# ============================================================================
# Stop the router and llama-server, releasing the model from RAM (mmap is
# freed on exit).
#   ./scripts/stop.sh
# ============================================================================
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

stop_pid "$ROUTER_PID_FILE" "router serve" "router"
stop_pid "$LLAMA_PID_FILE" llama-server "llama-server"
# Stop the optional SearXNG container too (the agent auto-starts it on the first
# web_search). Best-effort: skip silently if docker or the compose profile is absent.
if command -v docker >/dev/null 2>&1; then
  (cd "$REPO_DIR" && docker compose --profile web-search stop searxng) >/dev/null 2>&1 || true
fi
# Note: with mmap (default) the model pages are dropped from RAM automatically
# once the process exits — nothing else to do.
