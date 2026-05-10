#!/usr/bin/env bash
# Polls GET /health on every active environment every 30 seconds.
# Writes results to logs/<env_id>/health.log.
# After 3 consecutive failures, marks the env status as "degraded".
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
ENVS_DIR="$ROOT_DIR/envs"
LOGS_DIR="$ROOT_DIR/logs"
NGINX_BASE="http://localhost:8080"

# Read a single field from a JSON file — no jq needed
json_get() { python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d.get(sys.argv[2],'') or '')" "$1" "$2"; }

# Atomically update the 'status' field in a JSON state file
set_status() {
  local FILE="$1" VAL="$2"
  python3 - "$FILE" "$VAL" <<'PYEOF'
import json, sys, os
path, val = sys.argv[1], sys.argv[2]
with open(path) as f: d = json.load(f)
d['status'] = val
tmp = path + '.tmp'
with open(tmp, 'w') as f: json.dump(d, f, indent=2)
os.replace(tmp, path)
PYEOF
}

# Track consecutive failures per env in a temp directory
FAIL_DIR=$(mktemp -d /tmp/sandbox-health-XXXXXX)
trap 'rm -rf "$FAIL_DIR"' EXIT

log_health() {
  local ENV_ID="$1" TS="$2" STATUS="$3" LATENCY="$4"
  local LOG="$LOGS_DIR/$ENV_ID/health.log"
  mkdir -p "$(dirname "$LOG")"
  echo "$TS  status=$STATUS  latency=${LATENCY}ms" >> "$LOG"
}

echo "[health_poller] Started (PID $$). Polling every 30s."

while true; do
  for STATE_FILE in "$ENVS_DIR"/*.json; do
    [[ -f "$STATE_FILE" ]] || continue

    ENV_ID=$(json_get "$STATE_FILE" id)     2>/dev/null || continue
    STATUS=$(json_get "$STATE_FILE" status) 2>/dev/null || continue

    [[ -n "$ENV_ID" && "$ENV_ID" != "null" ]] || continue

    FAIL_COUNT_FILE="$FAIL_DIR/$ENV_ID"
    [[ -f "$FAIL_COUNT_FILE" ]] || echo "0" > "$FAIL_COUNT_FILE"

    URL="$NGINX_BASE/$ENV_ID/health"
    TS=$(date '+%Y-%m-%d %H:%M:%S')

    START=$(date +%s%3N)
    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "$URL" 2>/dev/null || echo "000")
    END=$(date +%s%3N)
    LATENCY=$(( END - START ))

    log_health "$ENV_ID" "$TS" "$HTTP_CODE" "$LATENCY"

    if [[ "$HTTP_CODE" == "200" ]]; then
      echo "0" > "$FAIL_COUNT_FILE"
      if [[ "$STATUS" == "degraded" ]]; then
        set_status "$STATE_FILE" "running"
        echo "[health_poller] ✓ $ENV_ID recovered (HTTP 200)"
      fi
    else
      FAILS=$(( $(cat "$FAIL_COUNT_FILE") + 1 ))
      echo "$FAILS" > "$FAIL_COUNT_FILE"
      echo "[health_poller] ✗ $ENV_ID: HTTP $HTTP_CODE (consecutive failures: $FAILS)"

      if (( FAILS >= 3 )) && [[ "$STATUS" != "degraded" ]]; then
        set_status "$STATE_FILE" "degraded"
        echo "[health_poller] ⚠ WARNING: $ENV_ID marked as DEGRADED after 3 consecutive failures"
      fi
    fi
  done

  sleep 30
done
