#!/usr/bin/env bash
# End-to-end check: ./scripts/smoke-test.sh [base-url]
# Retries for up to ~30s, because right after a rollout, Service routing can lag pod readiness by a moment.
set -euo pipefail
BASE="${1:-http://localhost:30080}"
CURL="curl -fsS --retry 10 --retry-delay 3 --retry-all-errors --max-time 5"
echo "GET $BASE/healthz";  $CURL "$BASE/healthz"
echo "GET $BASE/api/info"; $CURL "$BASE/api/info"; echo
echo "Smoke test passed."
