#!/usr/bin/env bash
# Simulates outages against a sandbox environment container.
# Modes: crash | pause | network | recover | stress
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

# ── Parse flags ────────────────────────────────────────────────────────────
ENV_ID=""
MODE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --env)    ENV_ID="$2";  shift 2 ;;
    --mode)   MODE="$2";    shift 2 ;;
    *)        echo "Unknown arg: $1"; exit 1 ;;
  esac
done

[[ -n "$ENV_ID" ]] || { echo "Usage: simulate_outage.sh --env <id> --mode <crash|pause|network|recover|stress>"; exit 1; }
[[ -n "$MODE"   ]] || { echo "--mode is required"; exit 1; }

STATE_FILE="$ROOT_DIR/envs/${ENV_ID}.json"
[[ -f "$STATE_FILE" ]] || { echo "ERROR: No state file for $ENV_ID"; exit 1; }

# Read a field from a JSON file using python3 (no jq dependency)
json_get() { python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d.get(sys.argv[2],'') or '')" "$1" "$2"; }

CONTAINER=$(json_get "$STATE_FILE" container)
NETWORK=$(json_get   "$STATE_FILE" network)

# ── Safety guard — never touch platform containers ─────────────────────────
for PROTECTED in sandbox-nginx sandbox-api sandbox-daemon; do
  if [[ "$CONTAINER" == "$PROTECTED" ]]; then
    echo "ERROR: Refusing to simulate outage against protected container '$CONTAINER'"
    exit 1
  fi
done

echo "[simulate_outage] env=$ENV_ID  container=$CONTAINER  mode=$MODE"

case "$MODE" in
  crash)
    docker kill "$CONTAINER"
    echo "✓ Container killed. Health monitor should flag this within 90s."
    ;;

  pause)
    docker pause "$CONTAINER"
    echo "✓ Container paused. Run with --mode recover to unpause."
    ;;

  network)
    docker network disconnect sandbox-gateway "$CONTAINER"
    echo "✓ Container disconnected from sandbox-gateway. Nginx will return 502."
    echo "  Run with --mode recover to reconnect."
    ;;

  recover)
    STATUS=$(docker inspect --format '{{.State.Status}}' "$CONTAINER" 2>/dev/null || echo "missing")
    if [[ "$STATUS" == "paused" ]]; then
      docker unpause "$CONTAINER"
      echo "✓ Container unpaused."
    elif [[ "$STATUS" == "exited" || "$STATUS" == "missing" ]]; then
      docker start "$CONTAINER" 2>/dev/null || true
      sleep 1
    fi
    # Reconnect to gateway in case it was disconnected
    docker network connect sandbox-gateway "$CONTAINER" 2>/dev/null || true
    echo "✓ Recovery complete for $CONTAINER."
    ;;

  stress)
    docker exec -d "$CONTAINER" stress-ng --cpu 2 --timeout 60s \
      && echo "✓ CPU stress started for 60s inside $CONTAINER." \
      || echo "stress-ng not available in container — install it in the demo-app image to use this mode."
    ;;

  *)
    echo "Unknown mode: $MODE. Valid: crash | pause | network | recover | stress"
    exit 1
    ;;
esac
