#!/usr/bin/env bash
# Creates a local certificate authority (once) and a wildcard certificate for
# *.${DOMAIN} signed by it. Import certs/local-ca.crt into your OS/browser trust
# store once; after that, browsers accept the local certs without warnings.
#
# The CA is limited (X.509 name constraint) to ${DOMAIN} and its subdomains,
# so even if its key leaked it could not be used to fake other websites.
#
# Usage: scripts/gen-local-certs.sh [--new-ca]
#   --new-ca  also replace the CA (you must import the new one again)
# Needs OpenSSL 3.x (Git Bash on Windows, macOS with Homebrew, Linux).
set -euo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1   # Git Bash: don't turn "/CN=..." into a Windows path

[ -f .env ] || { echo "No .env found. Run: cp .env.example .env" >&2; exit 1; }
DOMAIN=$(grep -E '^DOMAIN=' .env | cut -d= -f2- | tr -d '\r"')
[ -n "$DOMAIN" ] || { echo "DOMAIN is empty in .env" >&2; exit 1; }

openssl version | grep -q '^OpenSSL 3' || { echo "OpenSSL 3.x required" >&2; exit 1; }

DIR=certs
CA_KEY=$DIR/local-ca.key
CA_CRT=$DIR/local-ca.crt
CA_CN="Local Dev CA ($DOMAIN)"
CNF=$DIR/.openssl.cnf
mkdir -p "$DIR"

# Minimal config, so the system openssl.cnf adds no unexpected extensions.
printf '[req]\ndistinguished_name = dn\nprompt = no\n[dn]\n' > "$CNF"
trap 'rm -f "$CNF"' EXIT

# Reuse the existing CA unless it was made for another domain or --new-ca is set.
if [ -f "$CA_CRT" ] && [ "${1:-}" != "--new-ca" ]; then
  if ! openssl x509 -in "$CA_CRT" -noout -subject | grep -qF "($DOMAIN)"; then
    echo "certs/local-ca.crt was made for a different domain. Re-run with --new-ca." >&2
    exit 1
  fi
  echo "Reusing CA: $CA_CRT"
else
  echo "Creating CA: $CA_CRT (valid 10 years, limited to $DOMAIN)"
  openssl req -config "$CNF" -x509 -new -nodes \
    -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
    -keyout "$CA_KEY" -out "$CA_CRT" -days 3650 \
    -subj "/CN=$CA_CN" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -addext "nameConstraints=critical,permitted;DNS:$DOMAIN" \
    -addext "subjectKeyIdentifier=hash"
  echo ">> Import $CA_CRT into your trust store (see README, 'Trust the local CA')."
fi

echo "Creating server certificate for $DOMAIN and *.$DOMAIN (valid 397 days)"
openssl req -config "$CNF" -x509 -nodes \
  -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
  -keyout "$DIR/privkey.pem" -out "$DIR/fullchain.pem" -days 397 \
  -CA "$CA_CRT" -CAkey "$CA_KEY" \
  -subj "/CN=*.$DOMAIN" \
  -addext "subjectAltName=DNS:*.$DOMAIN,DNS:$DOMAIN" \
  -addext "basicConstraints=critical,CA:FALSE" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=serverAuth"

chmod 600 "$CA_KEY" "$DIR/privkey.pem" 2>/dev/null || true
echo "Done. Reload the proxy if it is running: scripts/reload.sh"
