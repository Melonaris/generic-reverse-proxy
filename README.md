# generic-reverse-proxy

One nginx entry point on ports 80/443 that routes requests to Docker services by
hostname (`video.example.com` → `video` container, `images.example.com` →
`images` container). Only nginx publishes ports. Adding a service means copying
one small config file.

Features:
- **Routing:** host-based routing over a shared Docker network.
- **TLS:** HTTPS with HTTP/2. The HTTP → HTTPS redirect is prepared but switched off for now ([TODO.md](TODO.md)).
- **Start order:** routed services start only after the proxy is healthy.
- **Rate limits:** per-IP requests/second, burst and concurrent connections, with a stricter limit on `/login`. Over the limit you get HTTP 429.
- **Basic protection:** unknown hosts are refused, slow clients time out, uploads are size-limited, and the nginx version is hidden.
- **Configuration:** everything is set in one file (`.env`), and the nginx configs are templates filled in from it.
- **Local and production:** a trusted local CA for warning-free local HTTPS, and Let's Encrypt wildcard certificates for production.
- **Demo:** four mock services, including one that calls another over the internal network, plus a test script.

## Requirements

| What | Version | Why |
|---|---|---|
| Docker with Compose v2 | any recent | runs everything |
| nginx (image, set in `.env`) | **≥ 1.25.1** | `http2 on;` directive (1.30.7 is used) |
| nginx | ≥ 1.19.4 | `ssl_reject_handshake` for unknown hosts |
| bash | Git Bash on Windows | scripts in `scripts/` |
| OpenSSL | 3.x | `gen-local-certs.sh` (ships with Git Bash) |

## Quick start (local)

```bash
cp .env.example .env                 # all settings live here
scripts/gen-local-certs.sh           # local CA + *.mydomain.test certificate
docker compose up -d --build         # proxy + 4 mock services
scripts/test.sh                      # end-to-end checks (takes a few minutes)
```

The certificate step is needed even for HTTP, because nginx loads the certificate
at start.

Then, to use it in a browser:
1. **Add hosts entries**: `scripts/hosts-entries.sh` prints the lines; paste them
   into `C:\Windows\System32\drivers\etc\hosts` (as admin) or `/etc/hosts`.
2. Open <http://service1.mydomain.test>, …, <http://service4.mydomain.test>.

HTTPS comes next: the steps are in [TODO.md](TODO.md).

Stop with `docker compose down`.

**Start order:** every routed service has `depends_on: proxy` with
`condition: service_healthy`, so nginx answers before any of them starts. The
proxy itself depends on nothing and keeps running when a service is down.

### Trust the local CA

`scripts/gen-local-certs.sh` creates `certs/local-ca.crt` once and reuses it, so you
import it only once. It is **name-constrained** to your `DOMAIN` (e.g. `mydomain.test`):
even if its key leaked, it could not issue certificates for other websites.

- **Windows (Chrome, Edge):** double-click `certs\local-ca.crt` → *Install Certificate* →
  *Current User* → *Place all certificates in the following store* → *Trusted Root
  Certification Authorities*. Or in PowerShell:
  `certutil -user -addstore Root certs\local-ca.crt`
- **Firefox:** *Settings → Privacy & Security → Certificates → View Certificates →
  Authorities → Import*, tick "trust this CA to identify websites".
  (Or set `security.enterprise_roots.enabled` to `true` in `about:config` to use the Windows store.)
- **macOS:** `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain certs/local-ca.crt`
- **Linux (Debian/Ubuntu):** copy to `/usr/local/share/ca-certificates/local-ca.crt`, run `sudo update-ca-certificates`.

To remove it later, delete "Local Dev CA (mydomain.test)" from the same store.
After changing `DOMAIN`, run `scripts/gen-local-certs.sh --new-ca` and import again.

## Folder layout

```
.
├── compose.yaml                  proxy, mock services, certbot (prod profile), network
├── TODO.md                       open tasks (local HTTPS)
├── .env.example                  every setting, documented; copy to .env (git-ignored)
├── proxy/
│   ├── Dockerfile                official nginx image + 2 small startup scripts
│   ├── entrypoint/
│   │   ├── 18-clean-rendered.sh  removes stale rendered configs before rendering
│   │   └── 40-periodic-reload.sh reloads nginx every RELOAD_INTERVAL (cert renewals)
│   └── templates/                rendered into /etc/nginx at start (${VARS} from .env)
│       ├── nginx.conf.template   main config: timeouts, rate limit zones, resolver
│       ├── conf.d/
│       │   ├── 00-default.conf.template  catch-all: refuses unknown hosts
│       │   └── serviceN.conf.template    one file per service
│       └── snippets/
│           ├── ssl.conf.template          certificate, protocols, HSTS
│           ├── https-redirect.conf.template  HTTP → HTTPS (commented out)
│           ├── limits.conf.template       default per-IP limits
│           ├── strict-limits.conf.template  stricter limit (login, auth)
│           ├── proxy.conf.template        proxy headers, websockets, timeouts
│           └── realip-{off,cloudflare,test}.conf.template  client IP detection
├── mocks/                        demo backends (plain nginx:alpine)
│   ├── service1/html/            static page
│   ├── service2/                 static page + internal /message endpoint
│   ├── service3/default.conf     echoes request headers, has /login
│   └── service4/                 page with a button that calls service2 internally
├── scripts/
│   ├── gen-local-certs.sh        local CA + wildcard cert
│   ├── test.sh                   end-to-end test
│   ├── reload.sh                 re-render templates, nginx -t, reload
│   ├── hosts-entries.sh          hosts-file lines for all services
│   ├── update-cloudflare-ips.sh  refresh Cloudflare IP ranges
│   └── certbot-entrypoint.sh     Let's Encrypt issue + renew loop (prod)
├── certs/                        local certs (only .gitkeep is tracked)
└── letsencrypt/                  created by certbot in prod (git-ignored)
```

## Configuration

All settings are in `.env` (copied from `.env.example`, where each one is explained):

| Group | Settings |
|---|---|
| Domain | `DOMAIN` — every service is `<name>.${DOMAIN}` |
| Ports | `PUBLISH_IP`, `HTTP_PORT`, `HTTPS_PORT` |
| Network | `PROXY_NETWORK`, `PROXY_SUBNET` |
| TLS | `SSL_CERT`, `SSL_KEY`, `SSL_PROTOCOLS`, `HSTS_MAX_AGE` |
| Rate limits | `RATE_LIMIT`, `RATE_LIMIT_BURST`, `STRICT_RATE_LIMIT`, `STRICT_RATE_LIMIT_BURST`, `CONN_LIMIT_PER_IP` |
| Clients | `CLIENT_MAX_BODY_SIZE`, `CLIENT_HEADER_TIMEOUT`, `CLIENT_BODY_TIMEOUT`, `SEND_TIMEOUT`, `KEEPALIVE_TIMEOUT` |
| Backends | `PROXY_CONNECT_TIMEOUT`, `PROXY_SEND_TIMEOUT`, `PROXY_READ_TIMEOUT` |
| Client IP | `REAL_IP_MODE` (`off`/`cloudflare`/`test`), `REAL_IP_TEST_TRUSTED` |
| Certificates | `RELOAD_INTERVAL`, `CERTBOT_VERSION`, `LE_EMAIL`, `LE_STAGING`, `CF_API_TOKEN` |

How it works: the official nginx image renders every `*.template` in
`proxy/templates/` with `envsubst` at start. `${UPPER_CASE}` names are replaced
(only the ones allowed by `NGINX_ENVSUBST_FILTER` in `compose.yaml`); nginx's own
lowercase `$variables` stay untouched.

Apply changes:
- edited a template → `scripts/reload.sh` (tests the config first, no downtime)
- edited `.env` → `docker compose up -d` (recreates containers whose settings changed)

## Add a service

Example: a `video` service at `https://video.${DOMAIN}`, listening on port 8080.

1. **Copy a config file**
   `cp proxy/templates/conf.d/service1.conf.template proxy/templates/conf.d/video.conf.template`
   and change three things: the comment, `server_name video.${DOMAIN};` and
   `set $backend video:8080;` (container name and its internal port).
2. **Add the container** to `compose.yaml`, on the `proxy` network, **without** `ports:`:
   ```yaml
     video:
       image: your/video-image:1.2.3
       restart: unless-stopped
       networks: [proxy]
       depends_on:              # start only after the proxy is healthy
         proxy:
           condition: service_healthy
   ```
   (A service from another compose project can join instead: declare
   `networks: { proxy: { external: true, name: proxy-net } }` there. `depends_on`
   can't point to another project, so start this proxy first.)
3. **Start and reload:** `docker compose up -d video && scripts/reload.sh`
4. **Local only:** add `127.0.0.1 video.mydomain.test` to your hosts file
   (the wildcard certificate already covers it). `scripts/test.sh` finds new
   services automatically; its routing check expects a "Mock Service N" page, so
   adjust that check for real services.
5. **Commit:** `git add -A && git commit -m "feat: add video service"`

Unknown or removed hosts are refused automatically, there's no list to maintain.
Because services are resolved per request, a stopped service returns 502 and
does not stop nginx from starting.

## Change an address

| What changes | Edit | Then |
|---|---|---|
| The domain for all services | `DOMAIN` in `.env` | `scripts/gen-local-certs.sh --new-ca`, import the new CA, `docker compose up -d`, update the hosts file |
| One hostname (`video` → `movies`) | `server_name` (and the comment) in that service's `conf.d` file | `scripts/reload.sh`, update the hosts file |
| A service's internal port | `set $backend name:PORT;` in its `conf.d` file; the container must listen on that port | `scripts/reload.sh` |
| A container's name | the service key in `compose.yaml` and `set $backend` in its `conf.d` file | `docker compose up -d --remove-orphans`, `scripts/reload.sh` |

- **Hosts file:** it is never updated automatically. `scripts/hosts-entries.sh`
  prints the current lines; replace the old ones in
  `C:\Windows\System32\drivers\etc\hosts` (as admin).
- **service2** is also named in `SERVICE4_MESSAGE_PEER` in `.env`.
- **Demo checks:** `scripts/test.sh` expects the names `service1`–`service4` and
  their "Mock Service N" pages. Adjust it when you replace the mocks.
- In production, `SSL_CERT` and `SSL_KEY` contain the domain too.

### Per-service options

Add these inside the service's `server` or `location` block:

```nginx
# Large uploads (e.g. 2 GB) for this service only
client_max_body_size 2g;

# Video / streaming / long-running requests
location / {
    include /etc/nginx/snippets/proxy.conf;
    proxy_buffering         off;     # pass data through immediately
    proxy_request_buffering off;     # stream uploads to the backend
    proxy_read_timeout      1h;      # long responses / websockets idle time
    proxy_pass http://$backend;
}

# Stricter limit on more paths (uploads, admin, …)
location ~ ^/(login|api/auth|upload) {
    include /etc/nginx/snippets/strict-limits.conf;
    include /etc/nginx/snippets/proxy.conf;
    proxy_pass http://$backend;
}
```

Websockets work out of the box (`Upgrade`/`Connection` headers are in `snippets/proxy.conf`).

### Basic auth for a service without its own login

```bash
mkdir -p proxy/auth
docker run --rm httpd:2.4-alpine htpasswd -nbB admin 'choose-a-password' > proxy/auth/video.htpasswd
```
Mount `./proxy/auth:/etc/nginx/auth:ro` in the proxy service and add to the
server block:
```nginx
auth_basic           "Restricted";
auth_basic_user_file /etc/nginx/auth/video.htpasswd;
```
`*.htpasswd` files are git-ignored.

## Service-to-service communication (service4 → service2)

Services on the same Docker network reach each other by **service name** —
`http://service2:80` — directly, without the proxy, TLS or rate limits.

The demo: service4's page has a button that calls `/api/message` on service4
itself. service4's nginx (`mocks/service4/default.conf.template`) forwards that to
`http://${MESSAGE_PEER}/message` (`SERVICE4_MESSAGE_PEER=service2:80` in `.env`)
and sets `X-Requested-By: service 4`. service2 answers
`Message from service 2 to service 4`.

- The browser only ever talks to service4. service2's `/message` is **blocked
  from outside** in `service2.conf.template` (`return 404`) and stays internal.
- The alternative — the browser calling `https://service2.${DOMAIN}` directly —
  goes through the proxy and needs CORS headers on service2. Use it for public
  APIs; use internal calls for anything that should not be public.
- In real apps, put the peer address in an environment variable (like
  `MESSAGE_PEER`) instead of hard-coding it.

## Rate limiting

Each client IP gets a "bucket" (nginx `limit_req`, leaky bucket):

| Setting | Default | Meaning |
|---|---|---|
| `RATE_LIMIT` | `10r/s` | sustained rate per IP |
| `RATE_LIMIT_BURST` | `20` | extra requests allowed at once; served without delay (`nodelay`) |
| `STRICT_RATE_LIMIT` | `1r/s` | for `/login`, `/api/auth` (in `service3`) |
| `STRICT_RATE_LIMIT_BURST` | `3` | so 4 quick login attempts pass, then 429 |
| `CONN_LIMIT_PER_IP` | `10` | open connections (HTTP/1.1) or in-flight requests (HTTP/2) per IP |

Everything beyond the limit gets **HTTP 429 Too Many Requests** and is logged as
a warning (`docker compose logs proxy`). The defaults are sized for a single user:
a browser loading one page can fire 10+ requests at once, which the burst
absorbs. Raise them if you see 429s during normal use; lower them for public sites.

Measured with `scripts/test.sh` (60 parallel requests): about **21 × 200 and 39 × 429**
(1 + burst of 20 allowed, the rest rejected). Login: `200 200 200 200 429 429 429 429`.

Where a location sets its own `limit_req` (the strict snippet), it **replaces**
the general limit for that path; it does not add to it.

## Protection

- **Unknown hosts:** `00-default.conf` closes HTTP connections without an answer
  (444) and refuses the TLS handshake on HTTPS — also for plain IP access, which
  is where most scanners start.
- **Slow clients:** header/body/send timeouts of 10 s, keepalive 15 s, timed-out
  connections are reset.
- **Upload size:** `CLIENT_MAX_BODY_SIZE` (10 MB), raise per service where needed.
- **Version hidden:** `server_tokens off` — headers and error pages say just `nginx`.
- **Headers:** HSTS (`HSTS_MAX_AGE`) and `X-Content-Type-Options: nosniff`.
- **Client IP spoofing:** `X-Forwarded-For` is set to the real peer, never appended
  from client input; `CF-Connecting-IP` is only trusted from configured proxies.

## Client IP behind Cloudflare

When nginx sits behind Cloudflare's proxy, every request comes from a Cloudflare
address, so rate limits would hit Cloudflare instead of the visitor. Set
`REAL_IP_MODE=cloudflare`: nginx then trusts Cloudflare's ranges
(`snippets/realip-cloudflare.conf.template`) and takes the client IP from
`CF-Connecting-IP`. Refresh the ranges now and then with
`scripts/update-cloudflare-ips.sh`.

**Locally** you can simulate it: `REAL_IP_MODE=test` trusts one fixed address on
the Docker network (`REAL_IP_TEST_TRUSTED`), and `scripts/test.sh` sends a request
from that address with a fake visitor IP:

```bash
REAL_IP_MODE=test docker compose up -d proxy
scripts/test.sh        # check 8 now includes the trusted-proxy test
docker compose up -d proxy   # back to the .env value
```

## Production certificates (Let's Encrypt)

Production uses one **wildcard certificate** (`example.com` + `*.example.com`) from
Let's Encrypt via the **DNS-01 challenge** at Cloudflare (`certbot/dns-cloudflare`).
It needs no open port for validation, covers every future service, and works with
or without Cloudflare's proxy. The `certbot` container runs only with the compose
profile `prod`.

1. Domain on Cloudflare DNS. Create an API token: *My Profile → API Tokens →
   Create Token → "Edit zone DNS"*, limited to your zone.
2. In `.env`: `DOMAIN=example.com`, `CF_API_TOKEN=…`, optionally `LE_EMAIL`,
   keep `LE_STAGING=1` for the first try.
3. Get the certificate (first time; this accepts the Let's Encrypt terms of service):
   `docker compose --profile prod run --rm certbot once`
4. Point nginx at it in `.env`:
   `SSL_CERT=/etc/letsencrypt/live/example.com/fullchain.pem`,
   `SSL_KEY=/etc/letsencrypt/live/example.com/privkey.pem`
5. Start: `docker compose --profile prod up -d` — certbot then checks for renewal
   every 12 h, nginx reloads every `RELOAD_INTERVAL` to pick up new certificates.
6. Staging works → set `LE_STAGING=0`, delete `letsencrypt/`, repeat step 3, restart.

Alternative when every host is proxied by Cloudflare (orange cloud): a free
**Cloudflare Origin Certificate** (valid 15 years, trusted only by Cloudflare) put
into `certs/` — no renewal at all, but it doesn't work for direct (grey cloud) access.

> Not verified here: the production path needs a real domain and token, so it
> was only checked for syntax (`docker compose --profile prod config`, `sh -n`).

## Testing

```bash
scripts/test.sh                 # through the published ports (like a browser)
TARGET=direct scripts/test.sh   # straight to the proxy container on the Docker network
LOAD_REQUESTS=100 scripts/test.sh
```

Checks: HTTP routing per service (or the HTTPS redirect once it is enabled), HTTPS
routing + HTTP/2 per service, a stopped service (502), refused
unknown hosts (HTTP and HTTPS) and bare IPs, hidden version and HSTS, the
service4→service2 call and the blocked internal path, the 200/429 split under
load, the strict `/login` limit, and client-IP spoofing protection. TLS is
verified against `certs/local-ca.crt` (no `-k`).

### Test by hand with curl

nginx picks the service by the `Host` header, which a browser takes from the URL.
curl can send that header itself, so you can test without touching the hosts file:
connect to `127.0.0.1` and say which site you want (PowerShell: `curl.exe`).

```bash
curl -i -H "Host: service1.mydomain.test" http://127.0.0.1/   # 200, "Mock Service 1"
curl -i -H "Host: unknown.mydomain.test"  http://127.0.0.1/   # "Empty reply": refused
docker compose stop service2
sleep 12                                                       # nginx caches DNS for 10s
curl -i -H "Host: service2.mydomain.test" http://127.0.0.1/   # 502, proxy still up
curl -i -H "Host: service1.mydomain.test" http://127.0.0.1/   # 200, others unaffected
docker compose start service2
```

Validate the config alone: `docker compose run --rm --no-deps proxy nginx -t`

## Troubleshooting

- **Port 80/443 already in use** (another web server, IIS, a dev tool): change
  `HTTP_PORT` in `.env`, stop the other program, or use `TARGET=direct` for tests.
  Note: a program bound to `127.0.0.1:80` wins over Docker for requests to
  `127.0.0.1`. Use `127.0.0.2` in the hosts file then (Windows routes all of
  `127.0.0.0/8` to loopback).
- **All local clients share one IP**: on Docker Desktop (Windows/macOS) published
  ports show the Docker gateway (e.g. `172.30.0.1`) as client IP. On a Linux
  server the real client IP arrives.
- **Browser warns about the certificate**: CA not imported, browser not restarted,
  or `DOMAIN` changed without `--new-ca`.

## Versioning

This folder is a git repository with Conventional Commits.

**Tracked**: everything needed to rebuild the setup — `compose.yaml`, proxy
templates and scripts, mock services, `.env.example` (placeholders only),
`certs/.gitkeep` (keeps the folder), this README.

**Ignored** (see `.gitignore`), because they are secret or machine-specific:

| Ignored | Why |
|---|---|
| `.env`, `.env.*` | your real settings and the Cloudflare API token |
| `certs/*`, `*.pem`, `*.key`, `*.crt` | private keys; a leaked CA key lets anyone fake your local sites |
| `letsencrypt/`, `certbot/` | Let's Encrypt account key and issued certificates |
| `*.htpasswd` | password hashes |
| OS/editor files | noise |

Rules:
- **One commit per change**, e.g. `feat: add video service`,
  `fix: raise upload limit for images`, `docs: …`, `chore: …`.
- Before committing, check no secrets are staged:
  `git ls-files | grep -E '\.(pem|key|crt)$|\.env$|htpasswd'` must print nothing.
- Tag working states: `git tag v0.1.0`.
- New settings go into `.env.example` with a safe placeholder.

## Going public later — checklist

- [ ] **Hosting decision** (home connection / VPS / VPN only): _to decide_
  - home: check for CGNAT (router WAN IP ≠ public IP) — then port forwarding won't
    work; dynamic IP needs dynamic DNS; forward only 80/443 to this machine
  - VPS: firewall allows only 22 (SSH, key-only), 80, 443
  - VPN only (e.g. Tailscale): no public ports, skip most of this list
- [ ] Domain registered, DNS at Cloudflare, `A`/`AAAA` records for `example.com` and `*.example.com`
- [ ] `DOMAIN` set to the real domain; Let's Encrypt staging works, then `LE_STAGING=0`
- [ ] `SSL_CERT`/`SSL_KEY` point to `/etc/letsencrypt/live/…`
- [ ] Behind Cloudflare proxy: `REAL_IP_MODE=cloudflare`, SSL mode **Full (strict)**,
      and the firewall only lets Cloudflare's IPs reach 80/443 (otherwise
      attackers bypass Cloudflare and its protection)
- [ ] `HSTS_MAX_AGE=31536000` once HTTPS works reliably
- [ ] Review rate limits for real traffic; add strict limits for every login/upload path
- [ ] Remove or replace the mock services
- [ ] Every service without its own login has basic auth (or stays internal)
- [ ] Optional hardening when needed: IP allow/deny lists, geo-blocking,
      user-agent blocking, fail2ban reading the proxy's 429/444 log lines
- [ ] Backups of `.env` and `letsencrypt/` stored safely (not in git)
- [ ] Image versions in `.env` updated regularly (`NGINX_VERSION`, `CERTBOT_VERSION`)
