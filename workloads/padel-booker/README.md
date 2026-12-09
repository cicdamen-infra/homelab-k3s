# padel-booker

Books a padel court every night. Source and image: [CICDamen/padel-booker](https://github.com/CICDamen/padel-booker)
(CI pushes `ghcr.io/cicdamen/padel-booker:main`; Renovate bumps the digest here).

- `booker` Deployment + Service: the booking API (FastAPI, headless Chromium). Only the CronJob's pods can reach it.
- `padel-booker` CronJob: at 00:01 Europe/Amsterdam posts the booking request to the API and waits for the result.
  `backoffLimit: 0`, so a failed night is one failed Job, never a second booking attempt.
- Booking request (time, duration, players, skip rules) and the booking site's login URL live in Secrets, not in Git:
  they hold personal data. The next night's run uses the current Secret.
- `ENABLE_BOOKING` in `booker.yaml`: `"false"` runs the whole flow without confirming. Set `"true"` to book.

## Secrets (by hand, not in Git)

```bash
kubectl -n padel-booker create secret generic padel-booker \
  --from-literal=API_USERNAME=admin \
  --from-literal=API_PASSWORD="$(openssl rand -base64 24)" \
  --from-literal=BOOKER_USERNAME='<booking-site login>' \
  --from-literal=BOOKER_PASSWORD='<booking-site password>' \
  --from-literal=BOOKING_LOGIN_URL='<booking-site login URL>'

# request.json: {"days_offset", "start_time", "duration_hours", "booker_first_name", "player_candidates",
#                "skip_weekends", "skip_dates", "conditional_skip_rules"}, see CICDamen/padel-booker
kubectl -n padel-booker create secret generic padel-booker-request --from-file=request.json
```
Change the request: recreate the Secret (`kubectl -n padel-booker create secret generic padel-booker-request
--from-file=request.json --dry-run=client -o yaml | kubectl apply -f -`).

## Operating

```bash
kubectl -n padel-booker create job test-$(date +%s) --from=cronjob/padel-booker   # run now
kubectl -n padel-booker get jobs                                                  # last 7 nights
kubectl -n padel-booker logs job/<job>                                            # outcome
kubectl -n padel-booker logs deploy/booker                                        # booking details
```
The node's clock must be synced (`timedatectl`: "System clock synchronized: yes"): slots open at midnight.
