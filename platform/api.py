"""
Sandbox Control API
Thin Flask wrapper around the platform shell scripts.
Runs on port 5001.
"""

import json
import os
import subprocess
import glob
import time
from flask import Flask, request, jsonify, abort

app = Flask(__name__)

# api.py lives at /app/api.py inside the container (WORKDIR /app)
# platform scripts are volume-mounted to /app/platform/
# envs, logs, nginx/conf.d are also volume-mounted under /app/
ROOT_DIR = os.path.dirname(os.path.abspath(__file__))   # /app
PLATFORM = os.path.join(ROOT_DIR, "platform")           # /app/platform  ← scripts live here
ENVS_DIR = os.path.join(ROOT_DIR, "envs")               # /app/envs
LOGS_DIR = os.path.join(ROOT_DIR, "logs")               # /app/logs


# ── Helpers ────────────────────────────────────────────────────────────────

def load_state(env_id: str) -> dict:
    path = os.path.join(ENVS_DIR, f"{env_id}.json")
    if not os.path.isfile(path):
        abort(404, description=f"Environment {env_id} not found")
    with open(path) as f:
        return json.load(f)


def all_states() -> list[dict]:
    states = []
    for path in glob.glob(os.path.join(ENVS_DIR, "*.json")):
        try:
            with open(path) as f:
                states.append(json.load(f))
        except (json.JSONDecodeError, OSError):
            pass
    return states


def ttl_remaining(state: dict) -> int:
    return max(0, state["created_at"] + state["ttl"] - int(time.time()))


def tail_file(path: str, n: int) -> list[str]:
    if not os.path.isfile(path):
        return []
    with open(path) as f:
        lines = f.readlines()
    return [l.rstrip() for l in lines[-n:]]


def run_script(script: str, *args: str) -> tuple[int, str, str]:
    result = subprocess.run(
        ["bash", os.path.join(PLATFORM, script), *args],
        capture_output=True, text=True
    )
    return result.returncode, result.stdout, result.stderr


# ── Routes ─────────────────────────────────────────────────────────────────

@app.route("/envs", methods=["POST"])
def create_env():
    """POST /envs  body: {"name": "myapp", "ttl": 1800}"""
    body = request.get_json(silent=True) or {}
    name = body.get("name", "myapp")
    ttl  = str(body.get("ttl", 1800))

    rc, stdout, stderr = run_script("create_env.sh", name, ttl)
    if rc != 0:
        return jsonify({"error": stderr or "create_env.sh failed"}), 500

    # Parse the env ID from script output
    env_id = None
    for line in stdout.splitlines():
        if "ID" in line and "env-" in line:
            env_id = line.split(":")[-1].strip()
            break

    return jsonify({"message": "Environment created", "env_id": env_id, "output": stdout}), 201


@app.route("/envs", methods=["GET"])
def list_envs():
    """GET /envs  — lists all active environments with TTL remaining."""
    states = all_states()
    result = [
        {**s, "ttl_remaining_s": ttl_remaining(s)}
        for s in states
    ]
    return jsonify(result)


@app.route("/envs/<env_id>", methods=["DELETE"])
def destroy_env(env_id: str):
    """DELETE /envs/:id"""
    load_state(env_id)   # 404 if not found
    rc, stdout, stderr = run_script("destroy_env.sh", env_id)
    if rc != 0:
        return jsonify({"error": stderr or "destroy_env.sh failed"}), 500
    return jsonify({"message": f"{env_id} destroyed"})


@app.route("/envs/<env_id>/logs", methods=["GET"])
def get_logs(env_id: str):
    """GET /envs/:id/logs  — last 100 lines of app.log."""
    load_state(env_id)
    log_path = os.path.join(LOGS_DIR, env_id, "app.log")
    lines = tail_file(log_path, 100)
    return jsonify({"env_id": env_id, "lines": lines, "count": len(lines)})


@app.route("/envs/<env_id>/health", methods=["GET"])
def get_health(env_id: str):
    """GET /envs/:id/health  — last 10 health-check results."""
    load_state(env_id)
    health_path = os.path.join(LOGS_DIR, env_id, "health.log")
    lines = tail_file(health_path, 10)
    return jsonify({"env_id": env_id, "checks": lines, "count": len(lines)})


@app.route("/envs/<env_id>/outage", methods=["POST"])
def trigger_outage(env_id: str):
    """POST /envs/:id/outage  body: {"mode": "crash"}"""
    load_state(env_id)
    body = request.get_json(silent=True) or {}
    mode = body.get("mode")
    if not mode:
        return jsonify({"error": "mode is required: crash|pause|network|recover|stress"}), 400

    rc, stdout, stderr = run_script("simulate_outage.sh", "--env", env_id, "--mode", mode)
    if rc != 0:
        return jsonify({"error": stderr or "simulate_outage.sh failed"}), 500
    return jsonify({"env_id": env_id, "mode": mode, "output": stdout})


# ── Entry point ────────────────────────────────────────────────────────────

if __name__ == "__main__":
    os.makedirs(ENVS_DIR, exist_ok=True)
    app.run(host="0.0.0.0", port=5001, debug=False)
