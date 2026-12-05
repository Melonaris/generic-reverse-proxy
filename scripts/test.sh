#!/usr/bin/env bash
# End-to-end test of the running stack.
# Check 0 uses this machine's curl against INGRESS_IP, once per site. All other
# checks use curl in a container on the Docker network (HTTP/2, parallel
# requests), because containers can't reach loopback-only published ports.
# TLS is verified against certs/local-ca.crt. No hosts file needed.
#
# Usage: scripts/compose.sh test        (stack must run: scripts/compose.sh up)
# For the trusted-proxy check, run the proxy in test mode first:
#   REAL_IP_MODE=test scripts/compose.sh up proxy   (back: scripts/compose.sh up proxy)
#
# Sites are read from .env (<NAME>_HOST). Placeholder sites get content, client IP
# and stop/start checks. Real apps are only expected to answer, are never stopped,
# and receive no passwords.
set -uo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1

docker compose config --quiet || { echo "Run it as: scripts/compose.sh test" >&2; exit 1; }

env_get() { grep -E "^$1=" .env | cut -d= -f2- | tr -d '\r"'; }
DOMAIN=$(env_get DOMAIN)
NETWORK=$(env_get PROXY_NETWORK)
TRUSTED_IP=$(env_get REAL_IP_TEST_TRUSTED)
CURL_IMAGE=curlimages/curl:8.17.0
LOAD_REQUESTS=${LOAD_REQUESTS:-60}

# A site is active if a service or a network alias has its name (the variable
# prefix in lower case: DAILY_DIGEST -> daily-digest). Services with a profile
# are switched off and don't appear.
ACTIVE=$( { docker compose config --services
            docker compose config | awk '/aliases:[[:space:]]*$/{f=1;next} f&&/^[[:space:]]*- /{sub(/^[[:space:]]*- /,"");print;next} {f=0}'
          } | tr -d '\r')
SERVICES=$(sed -nE 's/^([A-Z0-9_]+)_HOST=.*/\1/p' .env | tr 'A-Z_' 'a-z-')
SERVICES=$(for s in $SERVICES; do grep -qx "$s" <<<"$ACTIVE" && echo "$s"; done)
[ -n "$SERVICES" ] || { echo "No active site found." >&2; exit 1; }
host_of() { env_get "$(tr 'a-z-' 'A-Z_' <<<"$1")_HOST"; }

PLACEHOLDERS=$(for s in $SERVICES; do
  docker compose config "$s" 2>/dev/null | grep -q 'SERVICE_NAME:' && echo "$s"; done)
is_placeholder() { grep -qx "$1" <<<"$PLACEHOLDERS"; }
# What a site's answer should start with: "Service: <name>" or, for real apps, "app".
want() { if is_placeholder "$1"; then echo "Service: $1"; else echo "app"; fi; }
seen() { local m; m=$(grep -m1 '^Service:' <<<"$1"); echo "${m:-app}, $(tail -1 <<<"$1")"; }

FIRST=$(head -1 <<<"$SERVICES"); FIRST_HOST=$(host_of "$FIRST")
ECHO_SITE=$(head -1 <<<"$PLACEHOLDERS")   # placeholder used for header and stop checks
OTHER=$(grep -vx "${ECHO_SITE:-}" <<<"$SERVICES" | head -1)

PROXY_ID=$(docker compose ps -q proxy)
ADDR=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$NETWORK\").IPAddress}}" "$PROXY_ID")
RUN_NET=(--network "$NETWORK")
ADD_HOSTS=(--add-host "bare-ip:$ADDR" --add-host "unknown.$DOMAIN:$ADDR")
for s in $SERVICES; do ADD_HOSTS+=(--add-host "$(host_of "$s"):$ADDR"); done

# curl inside a container
c() { docker run --rm "${RUN_NET[@]}" "${ADD_HOSTS[@]}" -v "$PWD/certs/local-ca.crt:/ca.crt:ro" \
        "$CURL_IMAGE" -s --cacert /ca.crt --max-time 10 "$@"; }

pass=0; fail=0
check() { # check "<description>" "<actual>" "<expected regex>"
  if [[ "$2" =~ $3 ]]; then echo "  PASS  $1  ->  $2"; pass=$((pass+1))
  else echo "  FAIL  $1  ->  got: '$2', expected: /$3/"; fail=$((fail+1)); fi
}
url() { echo "$1://$2$3"; }   # url http|https <host> <path>
status() { c -o /dev/null -w '%{http_code}' "$1"; }
repeat() { # repeat <n> <url>  ->  "-o /dev/null <url>" n times (one -o per URL)
  local i; for ((i = 0; i < $1; i++)); do printf -- '-o\n/dev/null\n%s\n' "$2"; done
}

echo "Testing proxy $ADDR, sites: $(echo $SERVICES) (placeholders: $(echo ${PLACEHOLDERS:-none}))"

echo "== 0. Published address on this machine"
HTTP_PORT=$(env_get HTTP_PORT); HTTPS_PORT=$(env_get HTTPS_PORT); ip=$(env_get INGRESS_IP)
for s in $SERVICES; do
  h=$(host_of "$s")
  got=$(curl -s -m 5 -o /dev/null -w '%{http_code}' --resolve "$h:$HTTP_PORT:$ip" "http://$h:$HTTP_PORT/")
  check "http://$h via $ip:$HTTP_PORT" "$got" "^(200|301)$"
  body=$(curl -s -m 5 --cacert certs/local-ca.crt --ssl-no-revoke -w '\n%{http_code}' \
           --resolve "$h:$HTTPS_PORT:$ip" "https://$h:$HTTPS_PORT/")
  check "https://$h via $ip:$HTTPS_PORT" "$(seen "$body")" "^$(want "$s"), 200$"
done
bound=$(docker inspect -f '{{range $p, $l := .HostConfig.PortBindings}}{{range $l}}{{.HostIp}} {{end}}{{end}}' "$PROXY_ID" \
          | tr ' ' '\n' | sort -u | tr '\n' ' ')
open_wide=no; grep -qwE '127\.0\.0\.1|0\.0\.0\.0' <<<"$bound" && open_wide=yes
check "127.0.0.1 and 0.0.0.0 not used (bound: ${bound% })" "$open_wide" "^no$"

# The redirect counts as on when the snippet has an uncommented "return 301".
if grep -qE '^[[:space:]]*return 301' proxy/templates/snippets/https-redirect.conf.template; then
  echo "== 1. HTTP -> HTTPS redirect"
  for s in $SERVICES; do
    h=$(host_of "$s")
    got=$(c -o /dev/null -w '%{http_code} %{redirect_url}' "$(url http "$h" /some/path)")
    check "http://$h/some/path" "$got" "^301 https://$h/some/path$"
  done
else
  echo "== 1. Host-based routing over plain HTTP (redirect is disabled)"
  for s in $SERVICES; do
    h=$(host_of "$s")
    body=$(c -w '\n%{http_code}' "$(url http "$h" /)")
    check "http://$h/" "$(seen "$body")" "^$(want "$s"), 200$"
  done
fi

echo "== 2. Host-based routing over HTTPS"
for s in $SERVICES; do
  h=$(host_of "$s")
  body=$(c -w '\n%{http_code} HTTP/%{http_version}' "$(url https "$h" /)")
  check "https://$h/" "$(seen "$body")" "^$(want "$s"), 200 HTTP/2$"
done

echo "== 3. Unknown hosts are refused"
c -o /dev/null "$(url http "unknown.$DOMAIN" /)"; rc=$?
check "http://unknown.$DOMAIN (444: connection closed, no answer)" "curl exit $rc" "^curl exit (52|56)$"
c -o /dev/null "$(url https "unknown.$DOMAIN" /)"; rc=$?
check "https://unknown.$DOMAIN (TLS handshake refused)" "curl exit $rc" "^curl exit 35$"
c -o /dev/null "$(url http bare-ip /)"; rc=$?
check "http://<IP without hostname> (444)" "curl exit $rc" "^curl exit (52|56)$"

echo "== 4. Hardening headers"
hdrs=$(c -o /dev/null -D - "$(url https "$FIRST_HOST" /)" | tr -d '\r')
check "Server header hides version" "$(grep -i '^server:' <<<"$hdrs")" "^server: nginx$"
check "HSTS header set" "$(grep -i '^strict-transport-security:' <<<"$hdrs")" "max-age=[0-9]+"

echo "== 5. General rate limit: $LOAD_REQUESTS parallel requests to $FIRST"
sleep 3   # let the per-IP bucket refill after the tests above
mapfile -t args < <(repeat "$LOAD_REQUESTS" "$(url https "$FIRST_HOST" /)")
split=$(c --parallel --parallel-immediate --parallel-max "$LOAD_REQUESTS" -w '%{http_code}\n' "${args[@]}" \
          | sort | uniq -c | awk '{printf "%s x %s, ", $1, $2}')
echo "        status split: ${split%, }"
check "some requests allowed" "$split" "x 200"
check "excess requests get 429" "$split" "x 429"

# The strict path: the first exact "location = ..." in the site's config, else /login.
login_path=$(sed -nE 's/^[[:space:]]*location = ([^ ]+) .*/\1/p' "proxy/templates/conf.d/$FIRST.conf.template" | head -1)
login_path=${login_path:-/login}
echo "== 6. Strict limit on $login_path ($FIRST), plain GET requests"
sleep 2
mapfile -t args < <(repeat 8 "$(url https "$FIRST_HOST" "$login_path")")
codes=$(c -w '%{http_code} ' "${args[@]}")
check "8 quick requests: first one allowed, later ones 429" "$codes" "^(200|401|404|405) .*429"

echo "== 7. Client IP detection (spoofed CF-Connecting-IP header)"
if [ -z "$ECHO_SITE" ]; then
  echo "  SKIP  needs a placeholder site that shows the headers it receives"
else
  sleep 3
  eh=$(host_of "$ECHO_SITE")
  mode=$(docker compose exec -T proxy printenv REAL_IP_MODE 2>/dev/null | tr -d '\r')
  echo "        proxy runs with REAL_IP_MODE=$mode"
  got=$(c -H 'CF-Connecting-IP: 203.0.113.7' "$(url https "$eh" /)" | awk '/X-Real-IP/ {print $2}')
  check "untrusted client cannot fake its IP (backend sees real peer)" "$got" "^[0-9.]+$"
  [ "$got" = "203.0.113.7" ] && { echo "  FAIL  spoofed header was trusted"; fail=$((fail+1)); }
  if [ "$mode" = test ]; then
    got=$(docker run --rm --network "$NETWORK" --ip "$TRUSTED_IP" -v "$PWD/certs/local-ca.crt:/ca.crt:ro" \
          "$CURL_IMAGE" -s --cacert /ca.crt --connect-to "$eh:443:proxy:443" \
          -H 'CF-Connecting-IP: 203.0.113.7' "https://$eh/" | awk '/X-Real-IP/ {print $2}')
    check "trusted 'Cloudflare' at $TRUSTED_IP passes the real client IP" "$got" "^203\.0\.113\.7$"
  else
    echo "  SKIP  trusted-proxy check (needs REAL_IP_MODE=test, see header of this script)"
  fi
fi

echo "== 8. A stopped service gives 502; the proxy and other services stay up"
if [ -z "$ECHO_SITE" ]; then
  echo "  SKIP  no placeholder site; real apps are not stopped by this test"
else
  eh=$(host_of "$ECHO_SITE")
  trap 'docker compose start "$ECHO_SITE" >/dev/null 2>&1' EXIT   # restart even if interrupted
  docker compose stop "$ECHO_SITE" >/dev/null 2>&1
  sleep 12   # nginx caches DNS answers for 10s
  check "stopped $ECHO_SITE" "$(status "$(url https "$eh" /)")" "^502$"
  if [ -n "$OTHER" ]; then
    check "$OTHER still answers" "$(status "$(url https "$(host_of "$OTHER")" /)")" "^200$"
  else
    echo "  SKIP  other sites still answer (only one site is active)"
  fi
  docker compose start "$ECHO_SITE" >/dev/null 2>&1
  sleep 12
  check "$ECHO_SITE is back, without restarting the proxy" "$(status "$(url https "$eh" /)")" "^200$"
  trap - EXIT
fi

echo
echo "Result: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
