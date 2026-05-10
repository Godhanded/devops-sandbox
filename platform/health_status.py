#!/usr/bin/env python3
"""Called by 'make health' — prints status of all active environments."""
import json
import glob
import time
import os
import sys

envs_dir = os.path.join(os.path.dirname(__file__), "..", "envs")
logs_dir = os.path.join(os.path.dirname(__file__), "..", "logs")

files = sorted(glob.glob(os.path.join(envs_dir, "*.json")))
if not files:
    print("  No active environments.")
    sys.exit(0)

now = int(time.time())
for path in files:
    try:
        d = json.load(open(path))
    except Exception:
        continue
    env_id    = d.get("id", "?")
    name      = d.get("name", "?")
    status    = d.get("status", "?")
    created   = d.get("created_at", now)
    ttl       = d.get("ttl", 0)
    remaining = max(0, created + ttl - now)

    log_path = os.path.join(logs_dir, env_id, "health.log")
    last = "(no data yet)"
    if os.path.isfile(log_path):
        lines = open(log_path).readlines()
        last = lines[-1].rstrip() if lines else "(no data yet)"

    print(f"  {env_id} ({name}) — status={status}  TTL remaining={remaining}s")
    print(f"    last check: {last}")
