#!/bin/sh
# Entrypoint of the "certbot" container (compose profile "prod").
# Gets one Let's Encrypt wildcard certificate (${DOMAIN} + *.${DOMAIN}) via the
# DNS-01 challenge at Cloudflare, then renews it. No inbound port is needed.
#
#   once  get the certificate if missing, then exit   (first setup)
#   loop  get if missing, then try renewal every 12h  (default, long-running)
#
# The proxy reloads itself periodically (RELOAD_INTERVAL) to pick up renewals.
set -eu

: "${DOMAIN:?DOMAIN is not set}"
: "${CF_API_TOKEN:?CF_API_TOKEN is not set (see .env.example)}"
case "$CF_API_TOKEN" in replace-*) echo "CF_API_TOKEN is still the placeholder from .env.example" >&2; exit 1;; esac
MODE="${1:-loop}"

# Write the token to a private file inside the container only (never to disk on the host).
umask 077
CREDS=/tmp/cloudflare.ini
printf 'dns_cloudflare_api_token = %s\n' "$CF_API_TOKEN" > "$CREDS"

STAGING=""
[ "${LE_STAGING:-1}" = "1" ] && STAGING="--staging" && echo "Using Let's Encrypt STAGING (test certificates)."

if [ -n "${LE_EMAIL:-}" ]; then EMAIL="--email $LE_EMAIL"; else EMAIL="--register-unsafely-without-email"; fi

if [ ! -f "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" ]; then
  echo "Requesting certificate for $DOMAIN and *.$DOMAIN"
  # shellcheck disable=SC2086
  certbot certonly --non-interactive --agree-tos $EMAIL $STAGING \
    --dns-cloudflare --dns-cloudflare-credentials "$CREDS" \
    --dns-cloudflare-propagation-seconds "${LE_DNS_PROPAGATION_SECONDS:-30}" \
    --key-type ecdsa \
    --cert-name "$DOMAIN" -d "$DOMAIN" -d "*.$DOMAIN"
else
  echo "Certificate for $DOMAIN already exists."
fi

[ "$MODE" = "once" ] && exit 0

while :; do
  certbot renew --non-interactive || echo "Renewal attempt failed, retrying in 12h."
  sleep 12h
done
