#!/usr/bin/env bash
# Tears down one sandbox environment: stops containers, removes network, cleans Nginx, archives logs.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

ENV_ID="${1:?Usage: destroy_env.sh <env-id>}"

STATE_FILE="$ROOT_DIR/envs/${ENV_ID}.json"
LOG_DIR="$ROOT_DIR/logs/$ENV_ID"
ARCHIVE_DIR="$ROOT_DIR/logs/archived/$ENV_ID"
NGINX_CONF="$ROOT_DIR/nginx/conf.d/${ENV_ID}.conf"

if [[ ! -f "$STATE_FILE" ]]; then
  echo "[destroy_env] ERROR: No state file for $ENV_ID — already destroyed?"
  exit 1
fi

# Read a field from a JSON file using python3 (no jq dependency)
json_get() { python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d.get(sys.argv[2],'') or '')" "$1" "$2"; }

echo "[destroy_env] Destroying $ENV_ID ..."

CONTAINER=$(json_get "$STATE_FILE" container)
NETWORK=$(json_get   "$STATE_FILE" network)
LOG_PID=$(json_get   "$STATE_FILE" log_pid)

# ── Kill log-shipping process ──────────────────────────────────────────────
PID_FILE="$LOG_DIR/log_ship.pid"
if [[ -f "$PID_FILE" ]]; then
  kill "$(cat "$PID_FILE")" 2>/dev/null || true
  rm -f "$PID_FILE"
elif [[ -n "$LOG_PID" && "$LOG_PID" != "null" ]]; then
  kill "$LOG_PID" 2>/dev/null || true
fi

# ── Stop & remove containers with this env label ───────────────────────────
docker ps -aq --filter "label=sandbox.env=$ENV_ID" | xargs -r docker rm -f

# ── Remove Docker network ──────────────────────────────────────────────────
docker network rm "$NETWORK" 2>/dev/null || true

# ── Remove Nginx config and reload ────────────────────────────────────────
if [[ -f "$NGINX_CONF" ]]; then
  rm -f "$NGINX_CONF"
  docker exec sandbox-nginx nginx -s reload 2>/dev/null || true
fi

# ── Archive logs ───────────────────────────────────────────────────────────
if [[ -d "$LOG_DIR" ]]; then
  mkdir -p "$ARCHIVE_DIR"
  cp -r "$LOG_DIR/." "$ARCHIVE_DIR/"
  rm -rf "$LOG_DIR"
fi

# ── Delete state file ──────────────────────────────────────────────────────
rm -f "$STATE_FILE"

echo "[destroy_env] ✓ $ENV_ID destroyed. Logs archived to $ARCHIVE_DIR"
