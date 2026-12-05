#!/usr/bin/env bash
# Prints one hosts-file line (INGRESS_IP <NAME>_HOST) per site in .env.
# A site that is not behind nginx yet has its own <NAME>_IP, which is used instead
# (only daily-digest, see TODO.md).
# Usage: scripts/hosts-entries.sh
# Add the output to your hosts file (needs admin rights):
#   Windows: C:\Windows\System32\drivers\etc\hosts
#   macOS/Linux: /etc/hosts
set -euo pipefail
cd "$(dirname "$0")/.."
value() { sed -nE "s/^$1=([^[:space:]#\"]+).*/\1/p" .env; }
ingress=$(value INGRESS_IP)
[ -n "$ingress" ] || { echo "INGRESS_IP is not set in .env (see .env.example)" >&2; exit 1; }
echo "# generic-reverse-proxy (local)"
for p in $(sed -nE 's/^([A-Z0-9_]+)_HOST=.*/\1/p' .env); do
  own=$(value "${p}_IP")
  echo "${own:-$ingress} $(value "${p}_HOST")"
done
