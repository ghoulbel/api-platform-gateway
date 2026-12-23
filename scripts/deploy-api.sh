#!/bin/sh
# Waits for the gateway controller, then deploys the SOAP Weather API.
# Runs as the one-shot `deploy-api` container; can also be run from the host:
#   MGMT_URL=http://localhost:9090 API_FILE=api/soap-weather-api.yaml ./scripts/deploy-api.sh
set -eu

MGMT_URL="${MGMT_URL:-http://gateway-controller:9090}"
API_FILE="${API_FILE:-/app/soap-weather-api.yaml}"
USER="${ADMIN_USERNAME:?ADMIN_USERNAME not set}"
PASS="${ADMIN_PASSWORD:?ADMIN_PASSWORD not set}"
AUTH="$USER:$PASS"

echo "Waiting for gateway controller at ${MGMT_URL} ..."
i=0
until curl -sf -u "$AUTH" "${MGMT_URL}/api/management/v1/rest-apis" >/dev/null 2>&1; do
  i=$((i + 1))
  if [ "$i" -ge 120 ]; then
    echo "Gateway controller was not ready after 120s" >&2
    exit 1
  fi
  sleep 1
done

if curl -sf -u "$AUTH" "${MGMT_URL}/api/management/v1/rest-apis" | grep -q 'soap-weather-api-v1.0'; then
  echo "API 'soap-weather-api-v1.0' is already deployed."
  exit 0
fi

echo "Deploying SOAP Weather API ..."
code=$(curl -sS -o /tmp/deploy-response.txt -w "%{http_code}" \
  -u "$AUTH" \
  -H "Content-Type: application/yaml" \
  -X POST "${MGMT_URL}/api/management/v1/rest-apis" \
  --data-binary "@${API_FILE}")

if [ "$code" = "200" ] || [ "$code" = "201" ]; then
  echo "API deployed: POST http://localhost:8080/soap-weather/v1.0/weather"
else
  echo "Deployment failed (HTTP ${code}):" >&2
  cat /tmp/deploy-response.txt >&2
  exit 1
fi
