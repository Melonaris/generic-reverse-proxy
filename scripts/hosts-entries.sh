#!/usr/bin/env bash
# Prints one hosts-file line (<NAME>_IP <NAME>_HOST) per site in .env.
# Usage: scripts/hosts-entries.sh
# Add the output to your hosts file (needs admin rights):
#   Windows: C:\Windows\System32\drivers\etc\hosts
#   macOS/Linux: /etc/hosts
set -euo pipefail
cd "$(dirname "$0")/.."
value() { sed -nE "s/^$1=([^[:space:]#\"]+).*/\1/p" .env; }
echo "# generic-reverse-proxy (local)"
for p in $(sed -nE 's/^([A-Z0-9_]+)_HOST=.*/\1/p' .env); do
  echo "$(value "${p}_IP") $(value "${p}_HOST")"
done
