# DevOps Sandbox Platform — Makefile
# Every action in the platform is driven from here.
# Run 'make help' to see all targets.

SHELL := /bin/bash
ROOT  := $(shell pwd)

# ENV and MODE are passed in for specific targets, e.g.: make destroy ENV=env-abc123
ENV  ?=
MODE ?=

.PHONY: help up down create destroy logs health simulate clean build nginx-check nginx-reload

# ── Help ───────────────────────────────────────────────────────────────────
help:
	@echo ""
	@echo "DevOps Sandbox Platform"
	@echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
	@echo "  make up                    Start Nginx, API, and cleanup daemon"
	@echo "  make down                  Stop everything and destroy all envs"
	@echo "  make build                 Build all Docker images"
	@echo "  make create                Create a new environment (prompts for name + TTL)"
	@echo "  make destroy ENV=<id>      Destroy a specific environment"
	@echo "  make logs    ENV=<id>      Tail the app log for an environment"
	@echo "  make health                Show health status of all active environments"
	@echo "  make simulate ENV=<id> MODE=<mode>  Trigger outage simulation"
	@echo "  make clean                 Wipe all state files, logs, and archives"
	@echo ""
	@echo "Simulation modes: crash | pause | network | recover | stress"
	@echo ""

# ── Build Docker images ────────────────────────────────────────────────────
build:
	@echo "[make] Building platform images..."
	docker build -t sandbox-demo-app:latest ./demo-app
	docker-compose build
	@echo "[make] ✓ All images built."

# ── Start platform services ────────────────────────────────────────────────
up:
	@echo "[make] Building demo-app image if needed..."
	docker build -q -t sandbox-demo-app:latest ./demo-app
	@echo "[make] Starting Nginx and API via Docker Compose..."
	docker-compose up -d --build
	@mkdir -p logs
	@echo "[make] Starting cleanup daemon in background (nohup)..."
	@nohup bash platform/cleanup_daemon.sh >> logs/cleanup.log 2>&1 & \
	  echo $$! > logs/cleanup_daemon.pid && \
	  echo "[make] Cleanup daemon started (PID $$(cat logs/cleanup_daemon.pid))"
	@echo "[make] Starting health poller in background (nohup)..."
	@nohup bash monitor/health_poller.sh >> logs/health_poller.log 2>&1 & \
	  echo $$! > logs/health_poller.pid && \
	  echo "[make] Health poller started (PID $$(cat logs/health_poller.pid))"
	@echo ""
	@echo "✓ Platform is up!"
	@echo "  Nginx  : http://localhost:8080"
	@echo "  API    : http://localhost:5001/envs"
	@echo ""

# ── Stop everything ────────────────────────────────────────────────────────
down:
	@echo "[make] Destroying all active environments..."
	@for f in envs/*.json; do \
	  [ -f "$$f" ] || continue; \
	  ID=$$(python3 -c "import json; d=json.load(open('$$f')); print(d.get('id',''))" 2>/dev/null); \
	  [ -n "$$ID" ] && bash platform/destroy_env.sh "$$ID" || true; \
	done
	@echo "[make] Stopping cleanup daemon..."
	@if [ -f logs/cleanup_daemon.pid ]; then \
	  kill $$(cat logs/cleanup_daemon.pid) 2>/dev/null || true; \
	  rm -f logs/cleanup_daemon.pid; \
	fi
	@echo "[make] Stopping health poller..."
	@if [ -f logs/health_poller.pid ]; then \
	  kill $$(cat logs/health_poller.pid) 2>/dev/null || true; \
	  rm -f logs/health_poller.pid; \
	fi
	@echo "[make] Stopping Docker Compose services..."
	docker-compose down
	@echo "[make] ✓ Everything stopped."

# ── Create environment ─────────────────────────────────────────────────────
create:
	@read -p "Environment name [myapp]: " NAME; \
	 NAME=$${NAME:-myapp}; \
	 read -p "TTL in seconds [1800]: " TTL; \
	 TTL=$${TTL:-1800}; \
	 bash platform/create_env.sh "$$NAME" "$$TTL"

# ── Destroy one environment ────────────────────────────────────────────────
destroy:
	@[ -n "$(ENV)" ] || { echo "Usage: make destroy ENV=<env-id>"; exit 1; }
	bash platform/destroy_env.sh "$(ENV)"

# ── Tail app logs ──────────────────────────────────────────────────────────
logs:
	@[ -n "$(ENV)" ] || { echo "Usage: make logs ENV=<env-id>"; exit 1; }
	@LOG="logs/$(ENV)/app.log"; \
	 [ -f "$$LOG" ] || LOG="logs/archived/$(ENV)/app.log"; \
	 [ -f "$$LOG" ] || { echo "No log found for $(ENV)"; exit 1; }; \
	 tail -f "$$LOG"

# ── Health status overview ─────────────────────────────────────────────────
health:
	@echo ""
	@echo "Environment Health Status"
	@echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
	@python3 platform/health_status.py
	@echo ""

# ── Nginx diagnostics ─────────────────────────────────────────────────────
nginx-check:
	@echo "=== conf.d files on host ==="
	@ls -la nginx/conf.d/ || echo "  (none)"
	@echo "=== conf.d files inside nginx container ==="
	@docker exec sandbox-nginx ls -la /etc/nginx/conf.d/ 2>/dev/null || echo "  container not running"
	@echo "=== nginx config test ==="
	@docker exec sandbox-nginx nginx -t 2>&1 || true

nginx-reload:
	@docker exec sandbox-nginx nginx -t && docker exec sandbox-nginx nginx -s reload && echo "✓ Nginx reloaded"

# ── Outage simulation ─────────────────────────────────────────────────────
simulate:
	@[ -n "$(ENV)"  ] || { echo "Usage: make simulate ENV=<env-id> MODE=<mode>"; exit 1; }
	@[ -n "$(MODE)" ] || { echo "Usage: make simulate ENV=<env-id> MODE=<mode>"; exit 1; }
	bash platform/simulate_outage.sh --env "$(ENV)" --mode "$(MODE)"

# ── Wipe all state ─────────────────────────────────────────────────────────
clean:
	@echo "[make] Wiping all state, logs, and archives..."
	@rm -rf envs/*.json logs/*/ logs/archived/ \
	        logs/cleanup.log logs/cleanup_daemon.pid \
	        logs/health_poller.log logs/health_poller.pid
	@rm -f  nginx/conf.d/*.conf
	@echo "[make] ✓ Clean."
