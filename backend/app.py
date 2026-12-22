"""Backend API: returns which pod answered, a request counter, and config status.

Also exposes Prometheus metrics at /metrics (request count and latency per endpoint).
"""
import os
import socket
import threading
import time

from flask import Flask, Response, g, jsonify, request
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

app = Flask(__name__)

_lock = threading.Lock()
_count = 0
_started = time.time()

REQUESTS = Counter(
    "http_requests_total", "HTTP requests handled", ["method", "endpoint", "status"]
)
LATENCY = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency in seconds",
    ["endpoint"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5),
)


@app.before_request
def _start_timer():
    g.start = time.perf_counter()


@app.after_request
def _record_metrics(response):
    if request.path != "/metrics":
        # Label by route pattern, not raw path, so label values stay bounded
        endpoint = request.url_rule.rule if request.url_rule else "unmatched"
        REQUESTS.labels(request.method, endpoint, str(response.status_code)).inc()
        LATENCY.labels(endpoint).observe(time.perf_counter() - g.start)
    return response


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


@app.get("/metrics")
def metrics():
    """Prometheus scrape endpoint."""
    return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)


if __name__ == "__main__":  # pragma: no cover  (local dev only; gunicorn runs the app)
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", "5000")))
