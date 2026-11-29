# TODO

## HTTPS locally

pmdb (movies) needs HTTPS for its login. HTTPS on port 443 already works for
clients that trust the local CA; only the redirect is switched off.

- [ ] Create the certificates if `certs/` is empty: `scripts/gen-local-certs.sh`
- [ ] Import `certs/local-ca.crt` into the trust store (README, "Trust the local CA")
- [ ] Add the hosts entries printed by `scripts/hosts-entries.sh`
- [ ] Open `https://movies.schwiede.com` and check there is no certificate warning
- [ ] Uncomment the redirect in `proxy/templates/snippets/https-redirect.conf.template`
- [ ] Run `scripts/reload.sh`, then `scripts/test.sh` (check 1 now tests the redirect)
- [ ] Update the README ("Quick start" and the TLS feature line) to say HTTPS is the default

## Migrate daily-digest to Docker

daily-digest is deactivated in `compose.yaml` (`profiles: [disabled]`) until then,
and `daily-digest.schwiede.com` is served by the app directly on Windows (its
`[server] bind` is `127.255.255.253`); the proxy leaves that address free.

- [ ] Do the app migrations needed to run it in a container
- [ ] Add a Dockerfile to the app
- [ ] Make it listen on `0.0.0.0` and the port `DAILY_DIGEST_PORT`
- [ ] Keep its data in a volume and its secrets in an ignored env file, not in the image
- [ ] Run its scheduled job in Docker as well
- [ ] Create `apps/daily-digest/compose.yaml` (README, "Add a service"), add it to `include:`
      and delete the placeholder block in `compose.yaml`
- [ ] Disable the Windows scheduled tasks "DailyDigest Server" and "DailyDigest Run"
- [ ] Uncomment the two `DAILY_DIGEST_IP` port lines in `compose.yaml`, then `docker compose up -d`
