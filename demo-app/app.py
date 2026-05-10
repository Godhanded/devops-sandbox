"""
Demo application for sandbox environments.
Provides / and /health endpoints.
"""

import os
import time
from flask import Flask, jsonify

app = Flask(__name__)

START_TIME = time.time()
ENV_ID = os.getenv("SANDBOX_ENV_ID", "unknown")
APP_NAME = os.getenv("SANDBOX_APP_NAME", "demo-app")


@app.route("/")
def index():
    return jsonify({
        "app":    APP_NAME,
        "env_id": ENV_ID,
        "uptime": round(time.time() - START_TIME, 1),
        "message": "Hello from the sandbox!"
    })


@app.route("/health")
def health():
    return jsonify({
        "status": "ok",
        "env_id": ENV_ID,
        "uptime": round(time.time() - START_TIME, 1)
    }), 200


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
