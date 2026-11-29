#!/usr/bin/env bash
# End-to-end test of the running stack.
# Uses curl in a container (HTTP/2, parallel requests, same on every OS) and
# trusts certs/local-ca.crt, so TLS is verified for real. No hosts file needed.
#
# Usage: scripts/test.sh                (stack must run: docker compose up -d)
#   TARGET=host    (default) through the published host ports, like a browser
#   TARGET=direct  straight to the proxy container on the Docker network; same
#                  nginx config, but skips port publishing (use it if another
#                  program on your machine already holds port 80 or 443)
# For the trusted-proxy check, run the proxy in test mode first:
#   REAL_IP_MODE=test docker compose up -d proxy    (back: docker compose up -d proxy)
set -uo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1

env_get() { grep -E "^$1=" .env | cut -d= -f2- | tr -d '\r"'; }
DOMAIN=$(env_get DOMAIN)
NETWORK=$(env_get PROXY_NETWORK)
TRUSTED_IP=$(env_get REAL_IP_TEST_TRUSTED)
CURL_IMAGE=curlimages/curl:8.17.0
LOAD_REQUESTS=${LOAD_REQUESTS:-60}
TARGET=${TARGET:-host}

# Services = every "server_name <name>.${DOMAIN}" in conf.d (except the catch-all).
SERVICES=$(grep -h 'server_name' proxy/templates/conf.d/*.template | grep -v '\*\.' \
  | sed -nE 's/.*server_name +([a-z0-9-]+)\.\$\{DOMAIN\}.*/\1/p')

if [ "$TARGET" = direct ]; then
  PROXY_IP=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$NETWORK\").IPAddress}}" \
             "$(docker compose ps -q proxy)")
  RUN_NET=(--network "$NETWORK"); ADDR=$PROXY_IP; HTTP_PORT=80; HTTPS_PORT=443
else
  RUN_NET=(); ADDR=host-gateway; HTTP_PORT=$(env_get HTTP_PORT); HTTPS_PORT=$(env_get HTTPS_PORT)
fi
ADD_HOSTS=(--add-host "bare-ip:$ADDR")
for s in $SERVICES unknown; do ADD_HOSTS+=(--add-host "$s.$DOMAIN:$ADDR"); done

# curl inside a container
c() { docker run --rm "${RUN_NET[@]}" "${ADD_HOSTS[@]}" -v "$PWD/certs/local-ca.crt:/ca.crt:ro" \
        "$CURL_IMAGE" -s --cacert /ca.crt --max-time 10 "$@"; }

pass=0; fail=0
check() { # check "<description>" "<actual>" "<expected regex>"
  if [[ "$2" =~ $3 ]]; then echo "  PASS  $1  ->  $2"; pass=$((pass+1))
  else echo "  FAIL  $1  ->  got: '$2', expected: /$3/"; fail=$((fail+1)); fi
}
url() { # url http|https <host> <path>
  local port=$HTTPS_PORT; [ "$1" = http ] && port=$HTTP_PORT
  echo "$1://$2:$port$3"
}
repeat() { # repeat <n> <url>  ->  "-o /dev/null <url>" n times (one -o per URL)
  local i; for ((i = 0; i < $1; i++)); do printf -- '-o\n/dev/null\n%s\n' "$2"; done
}

echo "Testing via TARGET=$TARGET ($ADDR), services: $(echo $SERVICES)"

# The redirect counts as on when the snippet has an uncommented "return 301".
if grep -qE '^[[:space:]]*return 301' proxy/templates/snippets/https-redirect.conf.template; then
  echo "== 1. HTTP -> HTTPS redirect"
  for s in $SERVICES; do
    got=$(c -o /dev/null -w '%{http_code} %{redirect_url}' "$(url http "$s.$DOMAIN" /some/path)")
    check "http://$s.$DOMAIN/some/path" "$got" "^301 https://$s.$DOMAIN/some/path$"
  done
else
  echo "== 1. Host-based routing over plain HTTP (redirect is disabled)"
  for s in $SERVICES; do
    body=$(c -w '\n%{http_code}' "$(url http "$s.$DOMAIN" /)")
    got="$(grep -oE 'Mock Service [0-9]+' <<<"$body" | head -1), $(tail -1 <<<"$body")"
    check "http://$s.$DOMAIN/" "$got" "^Mock Service ${s//[!0-9]/}, 200$"
  done
fi

echo "== 2. Host-based routing over HTTPS"
for s in $SERVICES; do
  body=$(c -w '\n%{http_code} HTTP/%{http_version}' "$(url https "$s.$DOMAIN" /)")
  got="$(grep -oE 'Mock Service [0-9]+' <<<"$body" | head -1), $(tail -1 <<<"$body")"
  check "https://$s.$DOMAIN/" "$got" "^Mock Service ${s//[!0-9]/}, 200 HTTP/2$"
done

echo "== 3. Unknown hosts are refused"
c -o /dev/null "$(url http "unknown.$DOMAIN" /)"; rc=$?
check "http://unknown.$DOMAIN (444: connection closed, no answer)" "curl exit $rc" "^curl exit (52|56)$"
c -o /dev/null "$(url https "unknown.$DOMAIN" /)"; rc=$?
check "https://unknown.$DOMAIN (TLS handshake refused)" "curl exit $rc" "^curl exit 35$"
c -o /dev/null "$(url http bare-ip /)"; rc=$?
check "http://<IP without hostname> (444)" "curl exit $rc" "^curl exit (52|56)$"

echo "== 4. Hardening headers"
hdrs=$(c -o /dev/null -D - "$(url https "service1.$DOMAIN" /)" | tr -d '\r')
check "Server header hides version" "$(grep -i '^server:' <<<"$hdrs")" "^server: nginx$"
check "HSTS header set" "$(grep -i '^strict-transport-security:' <<<"$hdrs")" "max-age=[0-9]+"

echo "== 5. Service-to-service call (service4 -> service2 on the Docker network)"
check "service4 /api/message" "$(c "$(url https "service4.$DOMAIN" /api/message)")" \
  "^Message from service 2 to service 4$"
check "service2 /message blocked from outside" \
  "$(c -o /dev/null -w '%{http_code}' "$(url https "service2.$DOMAIN" /message)")" "^404$"

echo "== 6. General rate limit: $LOAD_REQUESTS parallel requests to service1"
sleep 3   # let the per-IP bucket refill after the tests above
mapfile -t args < <(repeat "$LOAD_REQUESTS" "$(url https "service1.$DOMAIN" /)")
split=$(c --parallel --parallel-immediate --parallel-max "$LOAD_REQUESTS" -w '%{http_code}\n' "${args[@]}" \
          | sort | uniq -c | awk '{printf "%s x %s, ", $1, $2}')
echo "        status split: ${split%, }"
check "some requests allowed" "$split" "x 200"
check "excess requests get 429" "$split" "x 429"

echo "== 7. Strict limit on /login (service3)"
sleep 2
mapfile -t args < <(repeat 8 "$(url https "service3.$DOMAIN" /login)")
codes=$(c -w '%{http_code} ' "${args[@]}")
check "8 quick requests: first ones allowed, then 429" "$codes" "^200 (200 )*429 (429 )*$"

echo "== 8. Client IP detection (spoofed CF-Connecting-IP header)"
mode=$(docker compose exec -T proxy printenv REAL_IP_MODE 2>/dev/null | tr -d '\r')
echo "        proxy runs with REAL_IP_MODE=$mode"
got=$(c -H 'CF-Connecting-IP: 203.0.113.7' "$(url https "service3.$DOMAIN" /)" | awk '/X-Real-IP/ {print $2}')
check "untrusted client cannot fake its IP (backend sees real peer)" "$got" "^[0-9.]+$"
[ "$got" = "203.0.113.7" ] && { echo "  FAIL  spoofed header was trusted"; fail=$((fail+1)); }
if [ "$mode" = test ]; then
  got=$(docker run --rm --network "$NETWORK" --ip "$TRUSTED_IP" -v "$PWD/certs/local-ca.crt:/ca.crt:ro" \
        "$CURL_IMAGE" -s --cacert /ca.crt --connect-to "service3.$DOMAIN:443:proxy:443" \
        -H 'CF-Connecting-IP: 203.0.113.7' "https://service3.$DOMAIN/" | awk '/X-Real-IP/ {print $2}')
  check "trusted 'Cloudflare' at $TRUSTED_IP passes the real client IP" "$got" "^203\.0\.113\.7$"
else
  echo "  SKIP  trusted-proxy check (needs REAL_IP_MODE=test, see header of this script)"
fi

echo "== 9. A stopped service gives 502; the proxy and other services stay up"
trap 'docker compose start service1 >/dev/null 2>&1' EXIT   # restart it even if interrupted
docker compose stop service1 >/dev/null 2>&1
sleep 12   # nginx caches DNS answers for 10s
check "stopped service1" "$(c -o /dev/null -w '%{http_code}' "$(url https "service1.$DOMAIN" /)")" "^502$"
check "service2 still answers" "$(c -o /dev/null -w '%{http_code}' "$(url https "service2.$DOMAIN" /)")" "^200$"
docker compose start service1 >/dev/null 2>&1
sleep 12
check "service1 is back, without restarting the proxy" "$(c -o /dev/null -w '%{http_code}' "$(url https "service1.$DOMAIN" /)")" "^200$"
trap - EXIT

echo
echo "Result: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
