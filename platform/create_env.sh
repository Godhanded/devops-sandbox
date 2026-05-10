#!/usr/bin/env bash
# Creates an isolated sandbox environment with its own Docker network, app container, and Nginx route.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"

NAME="${1:-myapp}"
TTL="${2:-1800}"   # seconds; default = 30 minutes

# ── Unique ID ──────────────────────────────────────────────────────────────
ENV_ID="env-$(openssl rand -hex 4)"
CONTAINER_NAME="sandbox-${ENV_ID}"
NETWORK_NAME="sandbox-net-${ENV_ID}"
GATEWAY_NETWORK="sandbox-gateway"

ENVS_DIR="$ROOT_DIR/envs"
LOG_DIR="$ROOT_DIR/logs/$ENV_ID"
NGINX_CONF="$ROOT_DIR/nginx/conf.d/${ENV_ID}.conf"
STATE_FILE="$ENVS_DIR/${ENV_ID}.json"
CREATED_AT=$(date +%s)

mkdir -p "$ENVS_DIR" "$LOG_DIR"

echo "[create_env] Starting environment: name=$NAME  id=$ENV_ID  ttl=${TTL}s"

# ── Docker network ─────────────────────────────────────────────────────────
docker network create "$NETWORK_NAME" > /dev/null
docker network create "$GATEWAY_NETWORK" 2>/dev/null || true   # shared; may already exist

# ── App container ──────────────────────────────────────────────────────────
docker run -d \
  --name "$CONTAINER_NAME" \
  --network "$NETWORK_NAME" \
  --label "sandbox.env=$ENV_ID" \
  --label "sandbox.name=$NAME" \
  -e "SANDBOX_ENV_ID=$ENV_ID" \
  -e "SANDBOX_APP_NAME=$NAME" \
  sandbox-demo-app:latest > /dev/null

# Connect to gateway so Nginx can proxy to it
docker network connect "$GATEWAY_NETWORK" "$CONTAINER_NAME"

# Give the app a moment to bind its port
sleep 1

# ── Log shipping (Approach A) ──────────────────────────────────────────────
docker logs -f "$CONTAINER_NAME" >> "$LOG_DIR/app.log" 2>&1 &
LOG_PID=$!
echo "$LOG_PID" > "$LOG_DIR/log_ship.pid"

# ── Nginx config ───────────────────────────────────────────────────────────
cat > "$NGINX_CONF" <<EOF
# Auto-generated for env: ${ENV_ID}
# Redirect bare path (no trailing slash) so the proxy_pass always has a clean base
location = /${ENV_ID} {
    return 301 /${ENV_ID}/;
}
location /${ENV_ID}/ {
    proxy_pass         http://${CONTAINER_NAME}:5000/;
    proxy_set_header   Host              \$host;
    proxy_set_header   X-Real-IP         \$remote_addr;
    proxy_set_header   X-Forwarded-For   \$proxy_add_x_forwarded_for;
    proxy_set_header   X-Env-ID          ${ENV_ID};
    proxy_read_timeout 30s;
}
EOF

# Test the config before reloading — print the error and exit if invalid
docker exec sandbox-nginx nginx -t 2>&1 || {
  echo "[create_env] ERROR: nginx config test failed. See output above."
  rm -f "$NGINX_CONF"
  exit 1
}
docker exec sandbox-nginx nginx -s reload
echo "[create_env] Nginx reloaded. Conf written to: $NGINX_CONF"

# ── State file (atomic write) ──────────────────────────────────────────────
TEMP=$(mktemp)
cat > "$TEMP" <<EOF
{
  "id":          "${ENV_ID}",
  "name":        "${NAME}",
  "created_at":  ${CREATED_AT},
  "ttl":         ${TTL},
  "status":      "running",
  "container":   "${CONTAINER_NAME}",
  "network":     "${NETWORK_NAME}",
  "log_pid":     ${LOG_PID}
}
EOF
mv "$TEMP" "$STATE_FILE"

EXPIRES_AT=$(date -d "@$((CREATED_AT + TTL))" '+%Y-%m-%d %H:%M:%S' 2>/dev/null \
             || date -r "$((CREATED_AT + TTL))" '+%Y-%m-%d %H:%M:%S')

echo ""
echo "✓ Environment ready"
echo "  ID      : $ENV_ID"
echo "  Name    : $NAME"
echo "  URL     : http://localhost:8080/${ENV_ID}/"
echo "  Health  : http://localhost:8080/${ENV_ID}/health"
echo "  TTL     : ${TTL}s  (auto-destroys at $EXPIRES_AT)"
