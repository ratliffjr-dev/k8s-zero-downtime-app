FROM python:3.12-slim

# Run as an unprivileged user
RUN useradd --create-home --uid 10001 appuser
WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .
USER 10001

EXPOSE 5000
# 1 worker (so the in-memory counter is shared) x 8 threads; graceful 20s shutdown so rolling updates don't drop requests
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "--workers", "1", "--threads", "8", \
     "--graceful-timeout", "20", "--access-logfile", "-", "app:app"]
