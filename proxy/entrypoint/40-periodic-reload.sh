#!/bin/sh
# Reloads nginx every RELOAD_INTERVAL (e.g. 12h) in the background, so renewed
# certificates are picked up without a restart. RELOAD_INTERVAL=0 disables it.
# A reload only applies if the current config still passes "nginx -t".
interval="${RELOAD_INTERVAL:-0}"
[ "$interval" = "0" ] && exit 0

echo "$0: reloading nginx every $interval"
(
  while sleep "$interval"; do
    nginx -t -q && nginx -s reload
  done
) &
exit 0
