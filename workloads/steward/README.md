# steward

Personal assistant: answers "what's next?" from my calendar, writes a morning brief at 07:00, and alerts on calendar
conflicts. Read-only in this version: it cannot send, delete or pay.
Source and images: [CICDamen/steward](https://github.com/CICDamen/steward) (CI pushes
`ghcr.io/cicdamen/steward-app:main` and `ghcr.io/cicdamen/steward-gateway:main`; Renovate bumps the digests here).

- `steward` Deployment + Service (:3000): the installable web app (PWA), the chat API, the agent (Claude Agent SDK
  and its bundled CLI) and the scheduler (07:00 brief, conflict check every 30 min from 06:00 to 22:00, nightly
  retention). Holds no tool credentials.
- `gateway` Deployment + Service: holds every tool credential and enforces the action policy. Ports:
  - :8080 serves the read-only Google tools over MCP, plus the push API with fixed templates
  - :3128 is the CONNECT proxy that is the agent's only way to the model API
- Both pods run under gVisor, `replicas: 1` with `Recreate`, non-root, with a read-only root filesystem.
- `networkpolicy.yaml`:
  - steward accepts traffic only from Traefik, and can only reach the gateway (:8080, :3128) and DNS
  - the gateway accepts traffic only from steward, and can reach DNS and public :443
  - steward's `netpol-gate` init container refuses to start the app until the k8s API, the LAN and a public IP are
    unreachable from the pod
- `config.yaml`: `steward.yaml` for both pods (schedule, retention, model and auth mode, calendars).
- `ingress.yaml`: `https://steward.casperdamen.eu`, tailnet only. There is no app login; the tailnet is the boundary.
- PVCs (`local-path-retain`):
  - `steward-data`: chat history, briefs and agent transcripts, deleted after 90 days
  - `gateway-data`: the audit log (append-only, kept forever), session taint and push subscriptions
- **No backup.** Losing `steward-data` costs chat history. Losing `gateway-data` costs the audit log, and every device
  has to re-enable notifications.

## Secrets (by hand, not in Git)

```bash
# Shared caller token: the gateway accepts MCP and push calls only with it (both pods).
kubectl -n steward create secret generic steward-caller \
  --from-literal=STEWARD_CALLER_TOKEN="$(openssl rand -base64 32)"

# Model credential, steward pod only. It must match model.auth in config.yaml.
# oauth: a token from `claude setup-token` (Claude subscription).
kubectl -n steward create secret generic steward-model \
  --from-literal=CLAUDE_CODE_OAUTH_TOKEN='<token>'
# or api_key:
#   --from-literal=ANTHROPIC_API_KEY='<key>'

# Optional, steward pod only: my email addresses, so the agent recognises my own mail and notifications.
# Kept out of Git because this repo is public. The name lives in config.yaml (owner.name).
kubectl -n steward create secret generic steward-owner \
  --from-literal=STEWARD_OWNER_EMAILS='<work address>,<personal address>'

# Google (gateway only): run the steward repo's consent helper on a laptop. It prints the exact command,
# reading the refresh token from a file so it never lands in shell history:
#   pnpm --filter @steward/gateway auth:google
kubectl -n steward create secret generic gateway-google \
  --from-literal=GOOGLE_CLIENT_ID='<client id>' \
  --from-literal=GOOGLE_CLIENT_SECRET='<client secret>' \
  --from-file=GOOGLE_REFRESH_TOKEN=./google-refresh-token

# Web push keys (gateway only). Generate once; changing them invalidates every device's subscription.
#   pnpm --filter @steward/gateway exec web-push generate-vapid-keys --json
kubectl -n steward create secret generic gateway-vapid \
  --from-literal=VAPID_PUBLIC_KEY='<publicKey>' \
  --from-literal=VAPID_PRIVATE_KEY='<privateKey>' \
  --from-literal=VAPID_SUBJECT='mailto:<my address>'
```

Until all four exist, `/readyz` fails and names the missing settings (never the values), so the pod stays unready.

DNS (by hand): A record `steward.casperdamen.eu` → `100.80.102.19` at TransIP.

## Switching the model auth mode

1. Set `model.auth` in `config.yaml` (`oauth` or `api_key`). Bump `steward/config-hash` on both Deployments.
2. Replace `steward-model` with the matching variable.
3. Merge. Both pods restart, and the gateway rebuilds the proxy allowlist:
   - `api_key`: `api.anthropic.com`
   - `oauth`: `api.anthropic.com` and `platform.claude.com`

Anthropic's terms say products built on the Agent SDK should use API keys, not subscription logins. `oauth` is a
deliberate choice for a single-user tool, and `api_key` is the fallback.

## Operating

```bash
kubectl -n steward logs deploy/steward -c netpol-gate   # how long policy took to apply
kubectl -n steward logs deploy/steward                  # brief, conflict and retention runs
kubectl -n steward logs deploy/gateway                  # readiness, refused egress
kubectl -n steward exec deploy/gateway -- node -e \
  "const d=require('better-sqlite3')('/data/gateway.db',{readonly:true});console.table(d.prepare('SELECT ts,kind,tool,decision,reason FROM audit_log ORDER BY id DESC LIMIT 20').all())"
```

Notifications: enable them per device in the app's Settings. On iPhone, add the app to the Home Screen first
(iOS 16.4 or later).
