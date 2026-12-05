# generic-reverse-proxy

One nginx entry point on ports 80/443 that routes requests to Docker services by
hostname (`movies.schwiede.com` → pmdb app, `budget.schwiede.com` → budget
planner, `daily-digest.schwiede.com` → `daily-digest` container). Only nginx publishes ports: the sites are reached
over the Docker network and open nothing on your machine. The proxy listens on one
loopback address, `INGRESS_IP`, so `127.0.0.1` stays free for other work. All site
names point to it, and nginx picks the site by host name:

| Site | Address on this machine |
|---|---|
| `movies.schwiede.com` | `127.255.255.254` (`INGRESS_IP`) |
| `budget.schwiede.com` | `127.255.255.254` (`INGRESS_IP`) |
| `daily-digest.schwiede.com` | `127.255.255.253` (`DAILY_DIGEST_IP`, not nginx) |

For now `daily-digest` runs directly on Windows and listens on its own address
itself. The proxy does not claim that address, so never set `INGRESS_IP` to it.

Inside Docker, every app listens on port 8080. They don't collide, because each
container has its own address on the Docker network.

Features:
- **Routing:** host-based routing over a shared Docker network.
- **TLS:** HTTPS with HTTP/2. Plain HTTP is redirected to HTTPS for every site nginx serves.
- **Start order:** sites start only after the proxy is healthy.
- **Rate limits:** per-IP requests/second, burst and concurrent connections, with a stricter limit on `/login`. Over the limit you get HTTP 429.
- **Basic protection:** unknown hosts are refused, slow clients time out, uploads are size-limited, and the nginx version is hidden.
- **Configuration:** every address, port and limit is set in one file (`.env`), which Compose and the nginx templates read. The hosts file is the exception.
- **Local and production:** a trusted local CA for warning-free local HTTPS, and Let's Encrypt wildcard certificates for production.
- **Apps:** each app has its own folder under `apps/`. `movies` is the pmdb app with its database; `budget` is the budget planner (frontend, backend, database); `daily-digest` is served outside Docker until it is migrated; its placeholder is deactivated ([TODO.md](TODO.md)).

## Requirements

| What | Version | Why |
|---|---|---|
| Docker with Compose v2 | any recent | runs everything |
| nginx (image, set in `.env`) | **≥ 1.25.1** | `http2 on;` directive (1.30.7 is used) |
| nginx | ≥ 1.19.4 | `ssl_reject_handshake` for unknown hosts |
| bash | Git Bash on Windows | scripts in `scripts/` |
| OpenSSL | 3.x | `gen-local-certs.sh` (ships with Git Bash) |
| ghcr.io login | `read:packages` | the app images are private: `docker login ghcr.io` once |

## Quick start (local)

```bash
cp .env.example .env                 # host names, addresses, ports, limits
cp apps/pmdb/.env.example apps/pmdb/.env           # fill in, see "pmdb"
cp apps/budget/.env.example apps/budget/.env       # fill in, see "budget"
scripts/gen-local-certs.sh           # local CA + *.schwiede.com certificate
docker compose up -d                 # proxy, apps and databases; only pulls, never builds
scripts/test.sh                      # end-to-end checks (takes a few minutes)
```

nginx loads the certificate at start, so create it before the first start.

Then, to use it in a browser:
1. **Add hosts entries**: `scripts/hosts-entries.sh` prints the lines; paste them
   into `C:\Windows\System32\drivers\etc\hosts` (as admin) or `/etc/hosts`.
2. **Trust the local CA** (below), otherwise the browser warns about the
   certificate.
3. Open <https://movies.schwiede.com>. `http://` addresses redirect there.

While those hosts entries exist, this computer reaches your local setup instead
of any real site with these names.

The app images must be published and the two data volumes must exist (see "pmdb"
and "budget").

Stop with `docker compose down`.

**Start order:** every site has `depends_on: proxy` with
`condition: service_healthy`, so nginx answers before any of them starts. The
proxy itself depends on nothing and keeps running when a site is down.

### Trust the local CA

`scripts/gen-local-certs.sh` creates `certs/local-ca.crt` once and reuses it, so you
import it only once. It is **name-constrained** to your `DOMAIN` (e.g. `schwiede.com`):
even if its key leaked, it could not issue certificates for other domains.

- **Windows (Chrome, Edge):** double-click `certs\local-ca.crt` → *Install Certificate* →
  *Current User* → *Place all certificates in the following store* → *Trusted Root
  Certification Authorities*. Or in PowerShell:
  `certutil -user -addstore Root certs\local-ca.crt`
- **Firefox:** *Settings → Privacy & Security → Certificates → View Certificates →
  Authorities → Import*, tick "trust this CA to identify websites".
  (Or set `security.enterprise_roots.enabled` to `true` in `about:config` to use the Windows store.)
- **macOS:** `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain certs/local-ca.crt`
- **Linux (Debian/Ubuntu):** copy to `/usr/local/share/ca-certificates/local-ca.crt`, run `sudo update-ca-certificates`.

To remove it later, delete "Local Dev CA (schwiede.com)" from the same store.
After changing `DOMAIN`, run `scripts/gen-local-certs.sh --new-ca` and import again.

## Folder layout

```
.
├── compose.yaml                  proxy, placeholders, certbot, network, app includes
├── apps/
│   ├── pmdb/                     compose.yaml, .env.example
│   └── budget/                   compose.yaml, .env.example
├── TODO.md                       open tasks
├── .env.example                  every setting, documented; copy to .env (git-ignored)
├── proxy/
│   ├── entrypoint/               startup scripts, mounted into the official nginx image
│   │   ├── 18-clean-rendered.sh  removes stale rendered configs before rendering
│   │   └── 40-periodic-reload.sh reloads nginx every RELOAD_INTERVAL (cert renewals)
│   └── templates/                rendered into /etc/nginx at start (${VARS} from .env)
│       ├── nginx.conf.template   main config: timeouts, rate limit zones, resolver
│       ├── conf.d/
│       │   ├── 00-default.conf.template    catch-all (refuses unknown hosts), health check
│       │   ├── movies.conf.template        one file per site
│       │   ├── budget.conf.template
│       │   └── daily-digest.conf.template
│       └── snippets/
│           ├── ssl.conf.template             certificate, protocols, HSTS
│           ├── https-redirect.conf.template  HTTP → HTTPS redirect
│           ├── limits.conf.template          default per-IP limits
│           ├── strict-limits.conf.template   stricter limit (login, auth)
│           ├── proxy.conf.template           proxy headers, websockets, timeouts
│           └── realip-{off,cloudflare,test}.conf.template  client IP detection
├── placeholder/                  stand-in page for sites without a real app yet
├── scripts/
│   ├── gen-local-certs.sh        local CA + wildcard cert
│   ├── test.sh                   end-to-end test
│   ├── reload.sh                 re-render templates, nginx -t, reload
│   ├── hosts-entries.sh          hosts-file lines for all sites
│   ├── update-cloudflare-ips.sh  refresh Cloudflare IP ranges
│   └── certbot-entrypoint.sh     Let's Encrypt issue + renew loop (prod)
├── certs/                        local certs (only .gitkeep is tracked)
└── letsencrypt/                  created by certbot in prod (git-ignored)
```

## Configuration

All settings are in `.env` (copied from `.env.example`, where each one is explained):

| Group | Settings |
|---|---|
| Entrance | `INGRESS_IP`: the address on this machine where nginx listens, for all sites |
| Sites | `<NAME>_HOST`: host name. `DAILY_DIGEST_IP`: only until daily-digest runs in Docker, read by `hosts-entries.sh` |
| Domain | `DOMAIN`: parent domain of all hosts, used for certificates |
| Time zone | `TZ` (`Europe/Zurich`), used by every container including the apps |
| Ports on your machine | `HTTP_PORT`, `HTTPS_PORT` (proxy only, on `INGRESS_IP`) |
| Network | `PROXY_NETWORK`, `PROXY_SUBNET` |
| TLS | `SSL_CERT`, `SSL_KEY`, `SSL_PROTOCOLS`, `HSTS_MAX_AGE` |
| Rate limits | `RATE_LIMIT`, `RATE_LIMIT_BURST`, `STRICT_RATE_LIMIT`, `STRICT_RATE_LIMIT_BURST`, `CONN_LIMIT_PER_IP` |
| Clients | `CLIENT_MAX_BODY_SIZE`, `CLIENT_HEADER_TIMEOUT`, `CLIENT_BODY_TIMEOUT`, `SEND_TIMEOUT`, `KEEPALIVE_TIMEOUT` |
| Backends | `PROXY_CONNECT_TIMEOUT`, `PROXY_SEND_TIMEOUT`, `PROXY_READ_TIMEOUT` |
| Client IP | `REAL_IP_MODE` (`off`/`cloudflare`/`test`), `REAL_IP_TEST_TRUSTED` |
| Certificates | `RELOAD_INTERVAL`, `CERTBOT_VERSION`, `LE_EMAIL`, `LE_STAGING`, `CF_API_TOKEN` |

How it works: Compose reads `.env` and passes the values to the containers. The
official nginx image then renders every `*.template` in `proxy/templates/` with
`envsubst` at start. `${UPPER_CASE}` names are replaced (only the ones allowed by
`NGINX_ENVSUBST_FILTER` in `compose.yaml`); nginx's own lowercase `$variables`
stay untouched.

Apply changes:
- edited a template → `scripts/reload.sh` (tests the config first, no downtime)
- edited `.env` → `docker compose up -d` (recreates containers whose settings changed)

## Apps

Each real app lives in `apps/<name>/` with its own compose file and env files, and
is listed under `include:` in the main `compose.yaml`. `docker compose up -d` in
the project folder starts the proxy and all apps.

| Rule | pmdb example |
|---|---|
| Prefix every service, network and volume with the app name | `pmdb-app`, `pmdb-db`, `pmdb-pgdata` |
| Databases only on the app's private network | network `pmdb` |
| Only the web service joins `proxy`, with the site's name as alias | alias `movies` |
| Name a published image, never build it here | `ghcr.io/melonaris/pmdb-app:${APP_VERSION}` |
| The version is one line, `APP_VERSION` in the app's `.env` | image tag and the footer's version |
| The web service listens on port 8080, no `ports:` | `SERVER_PORT: "8080"`; the proxy reaches it over Docker |

All apps are one Compose project: `docker compose down` stops them all. To work on
one, name its services: `docker compose logs -f pmdb-app`,
`docker compose stop pmdb-app pmdb-db`. To remove an app, delete its `include`
line and run `docker compose up -d --remove-orphans`.

## Password hashes

The apps' login passwords go into their `.env` files as bcrypt hashes. Make them
with `hash-passwords.py` from my `tools` repository (several at once, duplicates
refused); its README has the details. With the tools installed here
(`sh ~/dev/git/tools/install.sh`, once per clone), from this folder:

```bash
python .tools/hash-passwords.py
```

Paste each hash **with the single quotes** it is printed in (the hash contains `$`).

## pmdb

Source and image come from the separate `personal-movie-database` project. The data
is in the Docker volume `pmdb-pgdata`, which is declared `external`: Compose never
creates or deletes it. On a new machine create it once with
`docker volume create pmdb-pgdata`.

| File (git-ignored) | Contents |
|---|---|
| `apps/pmdb/.env` | all pmdb settings: `APP_VERSION`, `POSTGRES_*`, password hashes (in single quotes), ranking secret, TMDB key |

In the source folder, `docker compose up` runs only its demo, which has its own
containers and never touches this data.

**New version**
1. Release it in the pmdb source folder (from a clean `develop`, Git Bash):
   `sh scripts/release.sh all 1.4.0`. It tags, builds and pushes the image.
2. Back up (below).
3. Set `APP_VERSION=1.4.0` in `apps/pmdb/.env`, then `docker compose up -d`
   here. Compose pulls the image; the footer shows `v1.4.0`.

The app may migrate the database on start. Going back means setting the older
number and `docker compose up -d`; after a migration it can also require
restoring the backup. A footer that follows `APP_VERSION` needs a release made
after this change: older images show the version built into them.

**Backup and restore** (Git Bash, in the pmdb source folder)
```bash
scripts/backup.sh                                  # writes backups/pmdb-<time>.dump
docker stop pmdb-app                               # restore refuses while the app runs
scripts/restore.sh backups/pmdb-<time>.dump        # replaces the whole database
docker start pmdb-app
```

**Change the database password.** Editing the files alone does nothing, because
Postgres reads them only for an empty volume.
```powershell
docker exec -it pmdb-db sh -c 'psql -U $POSTGRES_USER -d $POSTGRES_DB'
```
Type `\password`, enter the new one twice, then `\q`. Put the same value into
`apps/pmdb/.env` (letters and digits only), then run
`docker compose up -d`. If you also run pmdb from source, update its `.env` files.

## budget

Source and images come from the separate `personal-budget-planning` project:
`budget-planner-frontend` (nginx with the Angular app; passes `/api` to the
backend) and `budget-planner-backend`, always the same version. The data is in
the volume `budget-pgdata`, which is declared `external`: Compose never creates or
deletes it. Create it once, before the first start, with
`docker volume create budget-pgdata`. It is production's own; the demo in the source folder keeps its
database in memory.

| File (git-ignored) | Contents |
|---|---|
| `apps/budget/.env` | all budget settings, handed to the backend: `APP_VERSION`, `POSTGRES_*`, `APP_PASSWORD_HASH` (in single quotes) |

**New version**
1. Release it in the budget source folder (from a clean `develop`, Git Bash):
   `sh scripts/release.sh all 3.1.0`. It tags, builds and pushes both images.
2. Back up (below).
3. Set `APP_VERSION=3.1.0` in `apps/budget/.env`, then `docker compose up -d`
   here. The footer shows `v3.1.0`.

The backend may migrate the database on start. Going back means setting the older
number and `docker compose up -d`; after a migration, restore the backup too.

**Login** (from 2.0.0): one password, no user name. The setting is its bcrypt
hash; create the line for `apps/budget/.env` with (it asks for the password
twice, at least 12 characters):

```powershell
docker run --rm -it ghcr.io/melonaris/budget-planner-backend:3.0.0 hash-password
```

Keep the single quotes it prints: the hash contains `$` characters. The frontend
accepts the client's address only from `PROXY_SUBNET` (`TRUSTED_PROXY` in
`apps/budget/compose.yaml`), so the app's login limit counts per visitor.

**Upgrade to 3.0.0** (from 1.x or 2.0.0). 3.0.0 removes the users from the
database, so **going back needs the backup made just before**.
1. The database must hold one user at most, or 3.0.0 does not start (it changes
   nothing then):
   ```powershell
   docker exec budget-db psql -U budget -d budget -c "select id, username from app_user"
   ```
2. Back up (below) and keep the file.
3. In `apps/budget/.env` set `APP_VERSION=3.0.0`. Coming from 1.x, also add
   `APP_PASSWORD_HASH` and remove `APP_ADMIN_USERNAME` and `APP_ADMIN_PASSWORD`
   (note their values for a way back).
4. `docker compose up -d`. The data stays.

**Back from 3.0.0:** `docker stop budget-backend`, restore the backup (below,
without the last line), set the old `APP_VERSION`, then `docker compose up -d`.
Don't `docker start budget-backend` in between: it would migrate the restored
database again. What was entered after the upgrade is lost. For 1.x also add
`SERVER_SERVLET_SESSION_COOKIE_SECURE: "true"` to `budget-backend` →
`environment` in `apps/budget/compose.yaml`.

**Backup and restore** (Git Bash, in the budget source folder)
```bash
scripts/backup.sh                                  # writes backups/budget-<time>.dump
docker stop budget-backend                         # restore refuses while the backend runs
scripts/restore.sh backups/budget-<time>.dump      # replaces the whole database
docker start budget-backend
```

**Change the database password:** as for pmdb, with container `budget-db` and
`apps/budget/.env`.

### First start (once)

Publish the first release before you start. The database starts **empty**; data
of the former stack in the budget source folder is not taken over.

> Containers created before every app moved to port 8080 don't fit the files in
> this folder. If the old proxy restarts (also with Docker Desktop or the PC) or
> you run `scripts/reload.sh` before step 3, nginx looks for pmdb on port 8080
> while the old `pmdb-app` still listens on its former port: movies returns 502.
> Step 3 recreates both. No data is affected.

1. **Remove the former stack's containers**, if they are still there. Its volume
   `personal-budget-planning_db-data` stays, unused. **Don't add `-v`** if you
   want to keep that old data.
   ```bash
   docker compose -p personal-budget-planning down
   ```
2. **Settings** in this folder:
   - `apps/budget/.env` (from `.env.example`): `APP_VERSION`, `POSTGRES_*` with a
     password of your choice, and `APP_PASSWORD_HASH` for your login (see
     "Login" above).
   - `.env`: `BUDGET_HOST=budget.schwiede.com`.
   - hosts file: `127.255.255.254 budget.schwiede.com` (`INGRESS_IP`).
   - `docker login ghcr.io`, if not done yet. The existing local certificate
     (`*.schwiede.com`) already covers the new name.
3. **Create the data volume and start:** `docker volume create budget-pgdata`,
   then `docker compose up -d`. The proxy is recreated, so the other sites
   are away for a few seconds.
4. **Check** <https://budget.schwiede.com>: log in with the password of step 2;
   the footer shows the version.

## Add a service

Example: a `photos` app.

| File | What to add |
|---|---|
| `.env` and `.env.example` | `PHOTOS_HOST=photos.schwiede.com` |
| `compose.yaml`, `proxy` → `environment` | `PHOTOS_HOST: ${PHOTOS_HOST:?}` |
| `proxy/templates/conf.d/photos.conf.template` | a copy of `movies.conf.template`; replace `movies` with `photos` and `MOVIES_` with `PHOTOS_`, adjust the login path |
| `apps/photos/compose.yaml` and `include:` | the app (below), or a placeholder block in `compose.yaml` |
| hosts file | `127.255.255.254 photos.schwiede.com` (`INGRESS_IP`) |

```yaml
# apps/photos/compose.yaml
services:
  photos-app:
    image: ghcr.io/melonaris/photos:${APP_VERSION:?set it in apps/photos/.env}
    restart: unless-stopped
    depends_on:                    # start only after the proxy is healthy
      proxy:
        condition: service_healthy
    environment:
      PORT: "8080"                 # use the setting your app reads its port from
    networks:
      proxy:
        aliases: [photos]          # the name nginx forwards to
```

- The app must listen on port 8080 **on `0.0.0.0`** inside the container. An app
  bound to `127.0.0.1` can't be reached by the proxy (502).
- A placeholder instead (in `compose.yaml`, under `services`):
  ```yaml
    photos:
      <<: *placeholder
      environment:
        NGINX_ENVSUBST_FILTER: "^SERVICE_NAME$$"
        SERVICE_NAME: photos
  ```
- The variable prefix must match the site name (`daily-digest` → `DAILY_DIGEST_`),
  because the scripts find sites that way.

Then run `docker compose up -d` and commit, e.g. `feat: add photos service`.

Services on a shared network reach each other by name, without the proxy, TLS or
rate limits. Unknown or removed hosts are refused automatically. A stopped site
returns 502 and does not stop nginx.

## Change an address

| What changes | Edit | Then |
|---|---|---|
| A site's host name | `<NAME>_HOST` in `.env` | `docker compose up -d`, update the hosts file |
| The address on this machine (all sites) | `INGRESS_IP` in `.env` | `docker compose up -d`, update the hosts file |
| The domain | `DOMAIN` and every `<NAME>_HOST` in `.env` | `scripts/gen-local-certs.sh --new-ca`, import the new CA, `docker compose up -d`, update the hosts file |
| A service's name | its block in `compose.yaml`, the variable prefix (`.env`, `compose.yaml`) and its `conf.d` file | `docker compose up -d --remove-orphans`, update the hosts file if the host changed |

- Keep `.env.example` in step with `.env` (without secrets), so the change is
  versioned.
- **Hosts file:** it is never updated automatically. `scripts/hosts-entries.sh`
  prints the current lines; replace the old ones in
  `C:\Windows\System32\drivers\etc\hosts` (as admin).
- In production, `SSL_CERT` and `SSL_KEY` contain the domain too.

### Per-service options

Add these inside the site's `server` or `location` block:

```nginx
# Large uploads (e.g. 2 GB) for this site only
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

### Basic auth for a site without its own login

```bash
mkdir -p proxy/auth
docker run --rm httpd:2.4-alpine htpasswd -nbB admin 'choose-a-password' > proxy/auth/movies.htpasswd
```
Mount `./proxy/auth:/etc/nginx/auth:ro` in the proxy service and add to the
server block:
```nginx
auth_basic           "Restricted";
auth_basic_user_file /etc/nginx/auth/movies.htpasswd;
```
`*.htpasswd` files are git-ignored.

## Rate limiting

Each client IP gets a "bucket" (nginx `limit_req`, leaky bucket):

| Setting | Default | Meaning |
|---|---|---|
| `RATE_LIMIT` | `10r/s` | sustained rate per IP |
| `RATE_LIMIT_BURST` | `20` | extra requests allowed at once; served without delay (`nodelay`) |
| `STRICT_RATE_LIMIT` | `1r/s` | login: `/api/auth/login` (pmdb, budget), `/login` and `/api/auth` (daily-digest) |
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
  (444) and refuses the TLS handshake on HTTPS, also for plain IP access, which
  is where most scanners start.
- **Slow clients:** header/body/send timeouts of 10 s, keepalive 15 s, timed-out
  connections are reset.
- **Upload size:** `CLIENT_MAX_BODY_SIZE` (10 MB), raise per site where needed.
- **Version hidden:** `server_tokens off`, so headers and error pages say just `nginx`.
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
scripts/test.sh        # check 7 now includes the trusted-proxy test
docker compose up -d proxy   # back to the .env value
```

## Production certificates (Let's Encrypt)

Production uses one **wildcard certificate** (`example.com` + `*.example.com`) from
Let's Encrypt via the **DNS-01 challenge** at Cloudflare (`certbot/dns-cloudflare`).
It needs no open port for validation, covers every future site, and works with
or without Cloudflare's proxy. The `certbot` container runs only with the compose
profile `prod`.

1. You must own the domain. With its DNS at Cloudflare, create an API token:
   *My Profile → API Tokens → Create Token → "Edit zone DNS"*, limited to your zone.
2. In `.env`: `DOMAIN` and the `*_HOST` values, `CF_API_TOKEN=…`, optionally
   `LE_EMAIL`, keep `LE_STAGING=1` for the first try.
3. Get the certificate (first time; this accepts the Let's Encrypt terms of service):
   `docker compose --profile prod run --rm certbot once`
4. Point nginx at it in `.env`:
   `SSL_CERT=/etc/letsencrypt/live/example.com/fullchain.pem`,
   `SSL_KEY=/etc/letsencrypt/live/example.com/privkey.pem`
5. Start: `docker compose --profile prod up -d`. certbot then checks for renewal
   every 12 h, and nginx reloads every `RELOAD_INTERVAL` to pick up new certificates.
6. Staging works → set `LE_STAGING=0`, delete `letsencrypt/`, repeat step 3, restart.

Alternative when every host is proxied by Cloudflare (orange cloud): a free
**Cloudflare Origin Certificate** (valid 15 years, trusted only by Cloudflare) put
into `certs/`. No renewal at all, but it doesn't work for direct (grey cloud) access.

> Not verified here: the production path needs a real domain and token, so it
> was only checked for syntax (`docker compose --profile prod config`, `sh -n`).

## Testing

```bash
scripts/test.sh
LOAD_REQUESTS=100 scripts/test.sh
```

Checks: every site on the published address of this machine, the HTTPS redirect per site (or plain HTTP routing if the redirect is commented out), HTTPS
routing + HTTP/2 per site, refused unknown hosts (HTTP and HTTPS) and bare IPs,
hidden version and HSTS, the 200/429 split under load and the strict login limit.
TLS is verified against `certs/local-ca.crt` (no `-k`).

Client-IP spoofing and the stopped-site check (502) need an active placeholder.
Real apps are only expected to answer: the test never stops them and sends them no
passwords (the login limit is checked with plain GET requests).

### Test by hand with curl

nginx picks the site by the host name, which a browser takes from the URL. curl's
`--resolve` supplies the address for a name, so you can test without touching the
hosts file (PowerShell: `curl.exe`; `--ssl-no-revoke` is needed on Windows because
the local CA publishes no revocation list).

```bash
curl -i --resolve movies.schwiede.com:80:127.255.255.254 http://movies.schwiede.com/      # 301 to https
curl -i --cacert certs/local-ca.crt --ssl-no-revoke --resolve movies.schwiede.com:443:127.255.255.254 https://movies.schwiede.com/      # 200, the pmdb page
curl -i --resolve unknown.schwiede.com:80:127.255.255.254 http://unknown.schwiede.com/    # "Empty reply": refused
docker compose stop pmdb-app
sleep 12      # nginx caches DNS for 10s
curl -i --cacert certs/local-ca.crt --ssl-no-revoke --resolve movies.schwiede.com:443:127.255.255.254 https://movies.schwiede.com/      # 502, proxy still up
docker compose start pmdb-app
```

Validate the config alone: `docker compose run --rm --no-deps proxy nginx -t`

## Troubleshooting

- **Other programs on port 80/443:** on Windows, a program on `127.0.0.1` or
  `0.0.0.0` can run next to the proxy; requests to `INGRESS_IP` still reach
  nginx (checked with the proxy started first). If the proxy fails to start with
  "port is already allocated", find the program holding that address.
- **`INGRESS_IP`:** `127.255.255.255` can't be used (broadcast address). macOS
  needs an alias for an extra loopback address
  (`sudo ifconfig lo0 alias <address>`).
- **All local clients share one IP**: on Docker Desktop (Windows/macOS) published
  ports show the Docker gateway (e.g. `172.30.0.1`) as client IP. On a Linux
  server the real client IP arrives.
- **Browser warns about the certificate**: CA not imported, browser not restarted,
  or `DOMAIN` changed without `--new-ca`.

## Versioning

This folder is a git repository with Conventional Commits.

**Tracked**: everything needed to rebuild the setup: `compose.yaml`, proxy
templates and scripts, the placeholder, `.env.example` (no secrets),
`certs/.gitkeep` (keeps the folder), this README.

**Ignored** (see `.gitignore`), because they are secret or machine-specific:

| Ignored | Why |
|---|---|
| `.env`, `.env.*`, `*.env` (not the `.example` files) | your local settings and the Cloudflare API token |
| `certs/*`, `*.pem`, `*.key`, `*.crt` | private keys; a leaked CA key lets anyone fake your local sites |
| `letsencrypt/`, `certbot/` | Let's Encrypt account key and issued certificates |
| `*.htpasswd` | password hashes |
| OS/editor files | noise |

Rules:
- **One commit per change**, e.g. `feat: add photos service`,
  `fix: raise upload limit for movies`, `docs: …`, `chore: …`.
- Before committing, check no secrets are staged:
  `git ls-files | grep -E '\.(pem|key|crt)$|\.env$|htpasswd'` must print nothing.
- Tag working states: `git tag v0.1.0`.
- New settings go into `.env.example` with a safe placeholder.

## Going public later — checklist

- [ ] **Hosting decision** (home connection / VPS / VPN only): _to decide_
  - home: check for CGNAT (router WAN IP ≠ public IP), because port forwarding then
    won't work; a dynamic IP needs dynamic DNS; forward only 80/443 to this machine
  - VPS: firewall allows only 22 (SSH, key-only), 80, 443
  - VPN only (e.g. Tailscale): no public ports, skip most of this list
- [ ] Domain registered by you, DNS at Cloudflare, `A`/`AAAA` records for it and its subdomains
- [ ] `DOMAIN` and `*_HOST` set to the real names; Let's Encrypt staging works, then `LE_STAGING=0`
- [ ] `SSL_CERT`/`SSL_KEY` point to `/etc/letsencrypt/live/…`
- [ ] Behind Cloudflare proxy: `REAL_IP_MODE=cloudflare`, SSL mode **Full (strict)**,
      and the firewall only lets Cloudflare's IPs reach 80/443 (otherwise
      attackers bypass Cloudflare and its protection)
- [ ] `HSTS_MAX_AGE=31536000` once HTTPS works reliably
- [ ] Review rate limits for real traffic; add strict limits for every login/upload path
- [ ] In `compose.yaml`, replace the two `INGRESS_IP` `ports` lines with
      `"80:80"` and `"443:443"`, so the proxy is reachable from outside
- [ ] Replace the remaining placeholders with the real apps
- [ ] Every site without its own login has basic auth (or stays internal)
- [ ] Optional hardening when needed: IP allow/deny lists, geo-blocking,
      user-agent blocking, fail2ban reading the proxy's 429/444 log lines
- [ ] Backups of `.env` and `letsencrypt/` stored safely (not in git)
- [ ] Image versions in `.env` updated regularly (`NGINX_VERSION`, `CERTBOT_VERSION`)
