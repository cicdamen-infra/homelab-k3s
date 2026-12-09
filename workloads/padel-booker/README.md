# padel-booker

Books a padel court every night. Source and image: [CICDamen/padel-booker](https://github.com/CICDamen/padel-booker)
(CI pushes `ghcr.io/cicdamen/padel-booker:main`; Renovate bumps the digest here).

- `booker` Deployment + Service: the booking API (FastAPI, headless Chromium). Only the CronJob's pods can reach it.
- `padel-booker` CronJob: at 00:01 Europe/Amsterdam posts `request.json` to the API and waits for the result.
  `backoffLimit: 0`, so a failed night is one failed Job, never a second booking attempt.
- `request.json`: time, duration, players, skip rules. Edit in Git; the next night's run uses it.
- `ENABLE_BOOKING` in `booker.yaml`: `"false"` runs the whole flow without confirming. Set `"true"` to book.

## Secret (by hand, not in Git)

```bash
kubectl -n padel-booker create secret generic padel-booker \
  --from-literal=API_USERNAME=admin \
  --from-literal=API_PASSWORD="$(openssl rand -base64 24)" \
  --from-literal=BOOKER_USERNAME='<booking-site login>' \
  --from-literal=BOOKER_PASSWORD='<booking-site password>'
```

## Operating

```bash
kubectl -n padel-booker create job test-$(date +%s) --from=cronjob/padel-booker   # run now
kubectl -n padel-booker get jobs                                                  # last 7 nights
kubectl -n padel-booker logs job/<job>                                            # outcome
kubectl -n padel-booker logs deploy/booker                                        # booking details
```
The node's clock must be synced (`timedatectl`: "System clock synchronized: yes"): slots open at midnight.
