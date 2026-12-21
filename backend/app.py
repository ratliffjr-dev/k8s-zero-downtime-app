"""Backend API: returns which pod answered, a request counter, and config status."""
import os
import socket
import threading
import time

from flask import Flask, jsonify

app = Flask(__name__)

_lock = threading.Lock()
_count = 0
_started = time.time()


@app.get("/api/info")
def info():
    global _count
    with _lock:
        _count += 1
        count = _count
    return jsonify(
        hostname=socket.gethostname(),
        counter=count,
        environment=os.environ.get("APP_ENV", "local"),
        message=os.environ.get("APP_MESSAGE", "Hello from the backend"),
        api_key_configured=bool(os.environ.get("API_KEY")),   # never return the key itself
        uptime_seconds=round(time.time() - _started, 1),
    )


@app.get("/healthz")
def healthz():
    """Liveness: the process is up."""
    return jsonify(status="ok")


@app.get("/readyz")
def readyz():
    """Readiness: required config is present, so the pod can take traffic."""
    if not os.environ.get("API_KEY"):
        return jsonify(status="not ready", reason="API_KEY missing"), 503
    return jsonify(status="ready")


if __name__ == "__main__":  # pragma: no cover  (local dev only; gunicorn runs the app)
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", "5000")))
