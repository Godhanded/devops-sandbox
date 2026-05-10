# DevOps Sandbox Platform

A self-service platform where you can spin up isolated temporary environments, deploy apps into them, simulate outages, monitor health, and tear everything down — automatically or on demand.

Think of it as a miniature internal Heroku with a chaos-engineering toggle. Every environment is short-lived by design.

---

## Architecture

```
┌────────────────────────────────────────────────────────────────┐
│                        Single Linux VM                         │
│                                                                │
│  ┌─────────────┐   ┌────────────────┐   ┌──────────────────┐  │
│  │  make / CLI │   │  Control API   │   │  Cleanup Daemon  │  │
│  │  (Makefile) │──▶│  (Flask :5001) │   │ (cleanup_daemon) │  │
│  └─────────────┘   └───────┬────────┘   └────────┬─────────┘  │
│                            │ calls                │ calls      │
│                  ┌─────────▼──────────────────────▼──────────┐ │
│                  │         Platform Shell Scripts             │ │
│                  │  create_env.sh  destroy_env.sh            │ │
│                  │  simulate_outage.sh                        │ │
│                  └───────────────────┬────────────────────────┘ │
│                                      │ docker commands          │
│  ┌───────────────────────────────────▼────────────────────────┐ │
│  │                   Docker Engine                             │ │
│  │                                                             │ │
│  │  ┌──────────────┐    ┌──────────────┐                      │ │
│  │  │ sandbox-nginx│    │  sandbox-api │  (platform services)  │ │
│  │  │  (port 8080) │    │  (port 5001) │                      │ │
│  │  └──────┬───────┘    └──────────────┘                      │ │
│  │         │ sandbox-gateway network                          │ │
│  │  ┌──────▼──────┐  ┌─────────────┐  ┌─────────────┐       │ │
│  │  │sandbox-env-A│  │sandbox-env-B│  │sandbox-env-C│       │ │
│  │  │(demo-app)   │  │(demo-app)   │  │(demo-app)   │       │ │
│  │  └─────────────┘  └─────────────┘  └─────────────┘       │ │
│  └────────────────────────────────────────────────────────────┘ │
│                                                                │
│  ┌──────────────────────────────────────────────────────────┐  │
│  │ Health Poller (monitor/health_poller.sh — background)    │  │
│  └──────────────────────────────────────────────────────────┘  │
└────────────────────────────────────────────────────────────────┘
```

### How routing works

- **Nginx** is the single front door, listening on port 8080 on the host.
- Every time `create_env.sh` runs it writes one file to `nginx/conf.d/<ENV_ID>.conf` containing a `location /<ENV_ID>/` block that proxies to the app container.
- Nginx is told to reload (`nginx -s reload`) after every write or delete.
- The Nginx container and all app containers share the `sandbox-gateway` Docker bridge network so Nginx can resolve container hostnames.
- Each environment also gets its own isolated Docker network (`sandbox-net-<ENV_ID>`) for potential future container-to-container isolation within an env.

---

## Prerequisites

- Linux VM (Ubuntu 22.04 LTS recommended)
- Docker ≥ 24 and Docker Compose v2
- `jq`, `curl`, `openssl`, `bash` (standard on Ubuntu)
- Ports **8080** and **5001** free on the host

```bash
# Quick prerequisite install on Ubuntu
sudo apt-get update && sudo apt-get install -y docker.io docker-compose-v2 jq curl
sudo usermod -aG docker $USER   # log out and back in after this
```

---

## Quick Start — zero to first running environment in 4 commands

```bash
# 1. Clone the repo
git clone https://github.com/<your-username>/devops-sandbox.git
cd devops-sandbox

# 2. Build Docker images
make build

# 3. Start the platform (Nginx + API + cleanup daemon + health poller)
make up

# 4. Create your first environment
make create
# → prompts for name (e.g. "myapp") and TTL (e.g. 1800)
# → prints URL like http://localhost:8080/env-a1b2c3d4/
```

Visit the printed URL in your browser — you should see the demo app responding.

---

## Full Demo Walkthrough

### 1. Create an environment

```bash
make create
# Enter name: demo
# Enter TTL: 300   (5 minutes)

# Output:
# ✓ Environment ready
#   ID      : env-a1b2c3d4
#   Name    : demo
#   URL     : http://localhost:8080/env-a1b2c3d4/
#   Health  : http://localhost:8080/env-a1b2c3d4/health
#   TTL     : 300s  (auto-destroys at 2025-01-01 12:05:00)
```

### 2. Check health

```bash
make health

# Environment Health Status
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#   env-a1b2c3d4 (demo) — status=running  TTL remaining=280s
#     last check: 2025-01-01 12:00:20  status=200  latency=12ms
```

### 3. Tail logs

```bash
make logs ENV=env-a1b2c3d4
```

### 4. Simulate an outage

```bash
# Pause the container (simulates an unresponsive app)
make simulate ENV=env-a1b2c3d4 MODE=pause

# Watch health degrade (wait ~90s for 3 check failures)
make health
# → status=degraded

# Recover
make simulate ENV=env-a1b2c3d4 MODE=recover

make health
# → status=running
```

### 5. Use the API directly

```bash
# List all environments
curl http://localhost:5001/envs | jq .

# Create via API
curl -s -X POST http://localhost:5001/envs \
  -H "Content-Type: application/json" \
  -d '{"name":"api-test","ttl":600}' | jq .

# Trigger crash
curl -s -X POST http://localhost:5001/envs/env-a1b2c3d4/outage \
  -H "Content-Type: application/json" \
  -d '{"mode":"crash"}' | jq .

# Get last 10 health checks
curl http://localhost:5001/envs/env-a1b2c3d4/health | jq .

# Destroy
curl -X DELETE http://localhost:5001/envs/env-a1b2c3d4
```

### 6. Manual destroy

```bash
make destroy ENV=env-a1b2c3d4
# Logs are archived to logs/archived/env-a1b2c3d4/
```

### 7. Auto-destroy

The cleanup daemon polls every 60 seconds. Once the TTL expires the env is destroyed automatically. Watch it happen:

```bash
tail -f logs/cleanup.log
```

### 8. Tear everything down

```bash
make down     # destroys all envs and stops all platform services
make clean    # wipes state files, logs, and Nginx configs
```

---

## Makefile Reference

| Target | Description |
|--------|-------------|
| `make build` | Build all Docker images |
| `make up` | Start Nginx + API + daemon + health poller |
| `make down` | Stop everything, destroy all envs |
| `make create` | Interactive: create new environment |
| `make destroy ENV=<id>` | Destroy one environment |
| `make logs ENV=<id>` | Tail app log for an environment |
| `make health` | Show status of all active environments |
| `make simulate ENV=<id> MODE=<mode>` | Run outage simulation |
| `make clean` | Wipe all state, logs, archives |

Simulation modes: `crash` · `pause` · `network` · `recover` · `stress`

---

## API Reference

| Method | Path | Description |
|--------|------|-------------|
| `POST` | `/envs` | Create environment (body: `{"name":"x","ttl":1800}`) |
| `GET` | `/envs` | List all active environments + TTL remaining |
| `DELETE` | `/envs/:id` | Destroy an environment |
| `GET` | `/envs/:id/logs` | Last 100 lines of app.log |
| `GET` | `/envs/:id/health` | Last 10 health-check results |
| `POST` | `/envs/:id/outage` | Trigger outage (body: `{"mode":"crash"}`) |

---

## Project Structure

```
devops-sandbox/
├── platform/
│   ├── create_env.sh       # Create isolated environment
│   ├── destroy_env.sh      # Tear down environment
│   ├── cleanup_daemon.sh   # TTL expiry loop (runs every 60s)
│   ├── simulate_outage.sh  # Chaos engineering: crash/pause/network/recover
│   ├── api.py              # Flask control API
│   ├── requirements.txt
│   └── Dockerfile
├── nginx/
│   ├── nginx.conf          # Main config (includes conf.d/*.conf)
│   ├── conf.d/             # Per-env configs (runtime, gitignored)
│   └── Dockerfile
├── monitor/
│   └── health_poller.sh    # Polls /health every 30s, marks degraded after 3 failures
├── demo-app/
│   ├── app.py              # Simple Flask app with / and /health
│   ├── requirements.txt
│   └── Dockerfile
├── logs/                   # Runtime logs (gitignored)
├── envs/                   # Runtime state files (gitignored)
├── docker-compose.yml      # Platform services: nginx, api, daemon
├── Makefile
├── .env.example
├── .gitignore
└── README.md
```

---

## Log Shipping

This platform uses **Approach A** (simple): at container creation time, `docker logs -f <container> >> logs/<env_id>/app.log` is started as a background process. The PID is stored in `logs/<env_id>/log_ship.pid` and killed during destroy to prevent zombie processes.

To query logs by env ID:
```bash
make logs ENV=env-a1b2c3d4
# or directly:
tail -100 logs/env-a1b2c3d4/app.log
```

---

## Known Limitations

- **Single VM only** — no distributed state; envs cannot span multiple hosts.
- **Path-based routing** — environments are routed by URL prefix (`/<env_id>/`), not subdomain. Apps that use absolute redirects or root-relative assets may need adjustment.
- **No TLS** — Nginx serves plain HTTP. Add Certbot + Let's Encrypt for HTTPS.
- **Log shipping uses Approach A** — `docker logs -f` reads from Docker's JSON log driver. Very high-volume apps should use Approach B (Loki/Fluentd).
- **`stress` mode** requires `stress-ng` installed inside the demo-app container — not included by default to keep the image small.
- **API runs bash scripts synchronously** — creating/destroying large numbers of envs in parallel may block; a task queue (Celery, etc.) would be needed at scale.
