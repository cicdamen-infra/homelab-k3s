# padel-booker

Books a padel court every night, with a web UI to change what it books, start a run by hand and see past runs.
Source and image: [CICDamen/padel-booker](https://github.com/CICDamen/padel-booker)
(CI pushes `ghcr.io/cicdamen/padel-booker:main`; Renovate bumps the digest here).

- `booker` Deployment + Service: one pod serving the web UI and API (FastAPI, headless Chromium) and running the
  schedule (default 00:01 Europe/Amsterdam; slots open at midnight). `replicas: 1`, `Recreate`: never two schedulers.
- `booker-data` PVC (`local-path-retain`): SQLite with the booking preferences and the last 28 days of run history
  (the app prunes older runs daily). No backup: losing it costs the history and one screen of preferences.
- `ingress.yaml`: the UI at `https://padel.casperdamen.eu`, tailnet only (Traefik on the Tailscale IP plus the
  `tailscale-only` middleware), then the app's own Basic auth (`API_USERNAME`/`API_PASSWORD`).
- Booking preferences (time, duration, players, skip rules, schedule) are edited in the UI and stored on the PVC, not
  in Git: they hold personal data. A fresh volume starts with no preferences and the schedule off.
- `ENABLE_BOOKING` in `booker.yaml`: global safety switch. Anything but `"true"` forces every run to be a dry run.

## Secret (by hand, not in Git)

```bash
kubectl -n padel-booker create secret generic padel-booker \
  --from-literal=API_USERNAME=admin \
  --from-literal=API_PASSWORD="$(openssl rand -base64 24)" \
  --from-literal=BOOKER_USERNAME='<booking-site login>' \
  --from-literal=BOOKER_PASSWORD='<booking-site password>' \
  --from-literal=BOOKING_LOGIN_URL='<booking-site login URL>'
```

DNS (by hand): A record `padel.casperdamen.eu` → `100.80.102.19` at TransIP.

## Operating

Run now, change preferences and read run history in the UI. From the shell:

```bash
kubectl -n padel-booker logs deploy/booker            # scheduler and booking details
kubectl -n padel-booker exec deploy/booker -- ls /data # the SQLite database
```
The node's clock must be synced (`timedatectl`: "System clock synchronized: yes"): slots open at midnight.

## Retired

The `padel-booker` CronJob and the `padel-booker-request` Secret (the old request body) are gone. After the first
successful scheduled run from the UI, delete the Secret by hand:
`kubectl -n padel-booker delete secret padel-booker-request`.
