#!/usr/bin/env bash
# Runs forever in the background. Every 60 s it checks every env state file and destroys
# any environment whose TTL has expired.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

ENVS_DIR="$ROOT_DIR/envs"
LOG_FILE="$ROOT_DIR/logs/cleanup.log"

mkdir -p "$ENVS_DIR" "$(dirname "$LOG_FILE")"

# Read a field from a JSON file using python3 (no jq dependency)
json_get() { python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d.get(sys.argv[2],'') or '')" "$1" "$2"; }

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

log "Cleanup daemon started (PID $$)"

while true; do
  NOW=$(date +%s)

  for STATE_FILE in "$ENVS_DIR"/*.json; do
    [[ -f "$STATE_FILE" ]] || continue

    ENV_ID=$(json_get "$STATE_FILE" id)      || continue
    CREATED=$(json_get "$STATE_FILE" created_at) || continue
    TTL=$(json_get "$STATE_FILE" ttl)        || continue
    STATUS=$(json_get "$STATE_FILE" status)  || continue

    [[ -n "$ENV_ID" && "$ENV_ID" != "null" ]] || continue
    [[ "$CREATED" =~ ^[0-9]+$ ]] || continue
    [[ "$TTL"     =~ ^[0-9]+$ ]] || continue

    EXPIRES=$((CREATED + TTL))

    if (( NOW >= EXPIRES )); then
      log "TTL expired for $ENV_ID (status=$STATUS). Destroying..."
      bash "$SCRIPT_DIR/destroy_env.sh" "$ENV_ID" >> "$LOG_FILE" 2>&1 \
        && log "✓ $ENV_ID destroyed by cleanup daemon" \
        || log "✗ Failed to destroy $ENV_ID"
    else
      REMAINING=$((EXPIRES - NOW))
      log "  $ENV_ID: ${REMAINING}s remaining (status=$STATUS)"
    fi
  done

  sleep 60
done
