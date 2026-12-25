#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"

PORT="${PORT:-3000}"
export PORT

# The game is a self-contained static app. dist is retained inside the project.
run_timed() {
  /usr/bin/time -p "$@"
}

if [[ -f package.json ]]; then
  run_timed npm install --no-audit --no-fund
  if [[ -f package-lock.json ]] && npm pkg get scripts.build >/dev/null 2>&1; then
    run_timed npm run build
  fi
fi

DIST_DIR="$PROJECT_DIR"
if [[ -d "$PROJECT_DIR/dist" && -f "$PROJECT_DIR/dist/index.html" ]]; then
  DIST_DIR="$PROJECT_DIR/dist"
fi

if [[ ! -f "$DIST_DIR/index.html" ]]; then
  echo "Static deployment requires index.html in $DIST_DIR" >&2
  exit 1
fi

if [[ -n "${OPENCODE_WEB_DIR:-}" ]]; then
  run_timed mkdir -p "$OPENCODE_WEB_DIR"
  /usr/bin/time -p /usr/bin/python3 - <<PY
import json
from pathlib import Path
metadata = {"project": "$PROJECT_DIR", "directory": "$DIST_DIR"}
Path("$OPENCODE_WEB_DIR/deployment-output.json").write_text(json.dumps(metadata))
PY
fi

run_timed python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$DIST_DIR"
