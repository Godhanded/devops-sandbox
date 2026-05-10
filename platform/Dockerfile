FROM python:3.12-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    bash curl jq docker.io \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Only copy the API entrypoint.
# The platform scripts (create_env.sh, destroy_env.sh, etc.) are NOT baked into
# the image — they are volume-mounted at /app/platform/ at runtime via docker-compose.
# This means you can edit scripts on the host without rebuilding the image.
COPY api.py .

EXPOSE 5001
CMD ["python", "api.py"]
