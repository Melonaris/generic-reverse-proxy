#!/usr/bin/env bash
# Re-renders the templates (after editing a conf file, a snippet or .env values
# that the proxy already has) and reloads nginx without downtime.
# The config is tested first; on error, the running config stays active.
#
# Note: changed .env values only reach the container after
#   scripts/compose.sh up proxy
# Run this script as: scripts/compose.sh reload
# (that recreates the proxy, which also renders the templates).
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose exec -T proxy sh -c '
  export NGINX_ENTRYPOINT_QUIET_LOGS=1
  /docker-entrypoint.d/18-clean-rendered.sh &&
  /docker-entrypoint.d/20-envsubst-on-templates.sh &&
  nginx -t &&
  nginx -s reload &&
  echo "nginx reloaded"
'
