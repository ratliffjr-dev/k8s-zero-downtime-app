#!/usr/bin/env bash
# Quick check that the app answers end to end: ./scripts/smoke-test.sh [base-url]
set -euo pipefail
BASE="${1:-http://localhost:30080}"
echo "GET $BASE/healthz";  curl -fsS "$BASE/healthz"
echo "GET $BASE/api/info"; curl -fsS "$BASE/api/info"; echo
echo "Smoke test passed."
