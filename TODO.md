# TODO

## HTTPS locally

The certificates exist and the HTTP -> HTTPS redirect is on. Left to check:

- [ ] Open `https://movies.schwiede.com` in the browser and check there is no certificate warning
      (if there is one, see README, "Trust the local CA", and restart the browser)

## Migrate daily-digest to Docker

daily-digest is deactivated in `compose.yaml` (`profiles: [disabled]`) until then,
and `daily-digest.schwiede.com` is served by the app directly on Windows (its
`[server] bind` is `127.255.255.253`, `DAILY_DIGEST_IP` in `.env`); the proxy leaves that
address free.

- [ ] Do the app migrations needed to run it in a container
- [ ] Add a Dockerfile to the app
- [ ] Make it listen on `0.0.0.0` and port 8080, like every app
- [ ] Keep its data in a volume and its secrets in an ignored env file, not in the image
- [ ] Run its scheduled job in Docker as well
- [ ] Create `apps/daily-digest/compose.yaml` (README, "Add a service"), add it to `include:`
      and delete the placeholder block in `compose.yaml`
- [ ] Disable the Windows scheduled tasks "DailyDigest Server" and "DailyDigest Run"
- [ ] Run `docker compose up -d`
- [ ] Point its name to `INGRESS_IP`: delete `DAILY_DIGEST_IP` from `.env` and `.env.example`, run
      `scripts/hosts-entries.sh` and change the `daily-digest.schwiede.com` line in the hosts file

## Monitor the mini PC

Once the stack runs on the mini PC. A monitor on the mini PC cannot report that the
mini PC itself is down, so the signal has to go to a service outside it.

- [ ] Write a health check script that runs every 5 minutes on the mini PC: are all
      containers healthy and is the certificate not close to expiry (fewer than
      21 days left)? Send "all good" if so, "failed" if not
- [ ] Send a regular "still alive" signal from the mini PC to a service such as
      Healthchecks.io, which emails when the signal stops
- [ ] Keep the ping URL out of Git (it lets anyone send the signal)
- [ ] Test it: stop the signal and check that the email arrives
