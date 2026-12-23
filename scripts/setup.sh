#!/usr/bin/env bash
# One-time setup for the demo gateway: generates the listener certificate, the
# AES-256 encryption key, the admin credential (bcrypt hash in api-platform.env,
# plaintext only in .env for the one-shot deploy-api container) and .env.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -f .env && -f api-platform.env ]]; then
  echo "Setup already done (.env and api-platform.env exist). Skipping."
  exit 0
fi

command -v openssl >/dev/null 2>&1 || { echo "error: openssl is required" >&2; exit 1; }

mkdir -p resources/listener-certs resources/certificates resources/aesgcm-keys

restrict_container_read() {
  local file="$1"
  chmod 600 "$file"
  if command -v setfacl >/dev/null 2>&1 && setfacl -m "u:10001:r" "$file" 2>/dev/null; then
    return
  fi
  chmod 644 "$file"
}

if [[ ! -f resources/listener-certs/default-listener.crt || ! -f resources/listener-certs/default-listener.key ]]; then
  openssl req -x509 -newkey rsa:2048 -sha256 -days 365 -nodes \
    -keyout resources/listener-certs/default-listener.key \
    -out resources/listener-certs/default-listener.crt \
    -subj "/O=WSO2 API Platform/CN=localhost" \
    -addext "subjectAltName=DNS:localhost,DNS:*.localhost,DNS:host.docker.internal,IP:127.0.0.1" >/dev/null 2>&1
  echo "Generated self-signed listener certificate"
fi
chmod 644 resources/listener-certs/default-listener.crt
restrict_container_read resources/listener-certs/default-listener.key
cp resources/listener-certs/default-listener.crt resources/certificates/default-listener.crt

if [[ ! -f resources/aesgcm-keys/default-aesgcm256-v1.bin ]]; then
  ( umask 177; openssl rand 32 > resources/aesgcm-keys/default-aesgcm256-v1.bin )
  echo "Generated AES-256 encryption key"
fi
restrict_container_read resources/aesgcm-keys/default-aesgcm256-v1.bin

ADMIN_USERNAME="${ADMIN_USERNAME:-admin}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-20)}"

if command -v htpasswd >/dev/null 2>&1; then
  HASH="$(printf '%s' "$ADMIN_PASSWORD" | htpasswd -niB -C 10 "" | cut -d: -f2 | tr -d '\r\n')"
else
  HASH="$(printf '%s' "$ADMIN_PASSWORD" | docker run --rm -i httpd:2.4-alpine htpasswd -niB -C 10 "" | cut -d: -f2 | tr -d '\r\n')"
fi

umask 177
cat > api-platform.env <<EOF
GATEWAY_CONTROLLER_HOST=gateway-controller
LOG_LEVEL=info
APIP_GW_CONTROLLER_AUTH_BASIC_ADMIN_USERNAME=$ADMIN_USERNAME
APIP_GW_CONTROLLER_AUTH_BASIC_ADMIN_PASSWORD_HASH=$HASH
EOF

cat > .env <<EOF
COMPOSE_PROJECT_NAME=api-platform-gateway-demo
ADMIN_USERNAME=$ADMIN_USERNAME
ADMIN_PASSWORD=$ADMIN_PASSWORD
EOF
umask 022

echo "Setup complete."
echo
echo "  Admin user: $ADMIN_USERNAME"
echo "  Admin password: $ADMIN_PASSWORD"
echo
echo "Next step: docker compose up -d"
