#!/usr/bin/env bash
# Proves rolling updates don't drop traffic:
# hammers the app with requests while restarting every pod, then counts failures.
#   ./scripts/zero-downtime-test.sh [url] [seconds]
set -uo pipefail
URL="${1:-http://localhost:30080/api/info}"
DURATION="${2:-60}"
NS="k8s-app"

ok=0; fail=0
echo "Sending requests to $URL for ${DURATION}s while restarting all pods..."
( sleep 3
  kubectl -n "$NS" rollout restart deployment/frontend deployment/backend >/dev/null
  kubectl -n "$NS" rollout status deployment/backend --timeout=120s >/dev/null
  kubectl -n "$NS" rollout status deployment/frontend --timeout=120s >/dev/null
  echo "  rollout finished" ) &

end=$((SECONDS + DURATION))
while [ $SECONDS -lt $end ]; do
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$URL")
  if [ "$code" = "200" ]; then ok=$((ok+1)); else fail=$((fail+1)); echo "  failed request: HTTP $code"; fi
  sleep 0.1
done
wait

total=$((ok+fail))
echo
echo "Requests: $total   OK: $ok   Failed: $fail"
if [ "$fail" -eq 0 ]; then
  echo "Result: ZERO DOWNTIME during rolling restart"
else
  echo "Result: $fail failed requests"
fi

# In GitHub Actions, add the numbers to the run summary
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  { echo "### Zero-downtime rollout test"
    echo "| Requests | OK | Failed |"
    echo "|---|---|---|"
    echo "| $total | $ok | $fail |"; } >> "$GITHUB_STEP_SUMMARY"
fi

[ "$fail" -eq 0 ]   # non-zero exit if anything failed, so CI catches it
