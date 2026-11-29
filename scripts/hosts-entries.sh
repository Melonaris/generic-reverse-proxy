#!/usr/bin/env bash
# Prints hosts-file lines for every <NAME>_HOST in .env, for local testing.
# Usage: scripts/hosts-entries.sh [IP]   (default 127.0.0.1)
# Add the output to your hosts file (needs admin rights):
#   Windows: C:\Windows\System32\drivers\etc\hosts
#   macOS/Linux: /etc/hosts
set -euo pipefail
cd "$(dirname "$0")/.."
IP=${1:-127.0.0.1}
echo "# generic-reverse-proxy (local)"
sed -nE "s/^[A-Z0-9_]+_HOST=([^[:space:]#\"]+).*/$IP \1/p" .env
