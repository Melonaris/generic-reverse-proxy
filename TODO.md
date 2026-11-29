# TODO

## HTTPS locally

Until this is done, services are used over plain HTTP. HTTPS on port 443 already
works for clients that trust the local CA; only the redirect is switched off.

- [ ] Create the certificates if `certs/` is empty: `scripts/gen-local-certs.sh`
- [ ] Import `certs/local-ca.crt` into the trust store (README, "Trust the local CA")
- [ ] Add the hosts entries printed by `scripts/hosts-entries.sh`
- [ ] Open `https://service1.mydomain.test` and check there is no certificate warning
- [ ] Uncomment the redirect in `proxy/templates/snippets/https-redirect.conf.template`
- [ ] Run `scripts/reload.sh`, then `scripts/test.sh` (check 1 now tests the redirect)
- [ ] Update the README ("Quick start" and the TLS feature line) to say HTTPS is the default
