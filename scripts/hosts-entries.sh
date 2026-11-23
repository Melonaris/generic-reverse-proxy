#!/usr/bin/env bash
# Prints hosts-file lines for every service in conf.d, for local testing.
# Usage: scripts/hosts-entries.sh [IP]   (default 127.0.0.1)
# Add the output to your hosts file (needs admin rights):
#   Windows: C:\Windows\System32\drivers\etc\hosts
#   macOS/Linux: /etc/hosts
set -euo pipefail
cd "$(dirname "$0")/.."
IP=${1:-127.0.0.1}
DOMAIN=$(grep -E '^DOMAIN=' .env | cut -d= -f2- | tr -d '\r"')
echo "# generic-reverse-proxy (local)"
grep -h 'server_name' proxy/templates/conf.d/*.template | grep -v '\*\.' \
  | sed -nE 's/.*server_name +([a-z0-9-]+)\.\$\{DOMAIN\}.*/\1/p' \
  | while read -r s; do echo "$IP $s.$DOMAIN"; done
