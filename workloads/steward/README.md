# steward

Personal assistant: answers "what's next?" from my calendar, writes a morning brief at 07:00, alerts on calendar
conflicts, and on weekdays at 08:30, 12:30 and 16:30 puts Gmail reply drafts in threads that ask me for something.
It cannot send, delete or pay: I send every draft myself, and the gateway refuses any Gmail request other than reads
and draft writes. Its only calendar writes are private time blocks for my tasks.
Source and images: [CICDamen/steward](https://github.com/CICDamen/steward) (CI pushes
`ghcr.io/cicdamen/steward-app:main` and `ghcr.io/cicdamen/steward-gateway:main`; Renovate bumps the digests here).

- `steward` Deployment + Service (:3000): the installable web app (PWA), the chat API, the agent (Claude Agent SDK
  and its bundled CLI) and the scheduler (07:00 brief, conflict check every 30 min from 06:00 to 22:00, reply drafting
  on weekdays, nightly retention). Holds no tool credentials.
- `gateway` Deployment + Service: holds every tool credential and enforces the action policy. Ports:
  - :8080 serves the Google tools over MCP (reads, plus Gmail draft writes behind a proved mail guard), plus the push
    API with fixed templates
  - :3128 is the CONNECT proxy that is the agent's only way to the model API
- Both pods run under gVisor, `replicas: 1` with `Recreate`, non-root, with a read-only root filesystem.
- `networkpolicy.yaml`:
  - steward accepts traffic only from Traefik, and can only reach the gateway (:8080, :3128) and DNS
  - the gateway accepts traffic only from steward, and can reach DNS and public :443
  - steward's `netpol-gate` init container refuses to start the app until the k8s API, the LAN and a public IP are
    unreachable from the pod
- `config.yaml`: `steward.yaml` for both pods (schedule, retention, model and auth mode, calendars, reply drafting).
- `ingress.yaml`: `https://steward.casperdamen.eu`, tailnet only. There is no app login; the tailnet is the boundary.
- PVCs (`local-path-retain`):
  - `steward-data`: chat history, briefs, agent transcripts and draft run summaries, deleted after 90 days; writing-style
    rules (kept until I delete them)
  - `gateway-data`: the audit log (append-only, kept forever), session taint and push subscriptions
- **No backup.** Losing `steward-data` costs chat history. Losing `gateway-data` costs the audit log, and every device
  has to re-enable notifications.

## Secrets (by hand, not in Git)

```bash
# Shared caller token: the gateway accepts MCP and push calls only with it (both pods).
kubectl -n steward create secret generic steward-caller \
  --from-literal=STEWARD_CALLER_TOKEN="$(openssl rand -base64 32)"

# App token (both pods): opens the gateway's calendar write tools to the app, never to the agent. Needed while
# timeBlocks.enabled is on, and must differ from the caller token.
kubectl -n steward create secret generic steward-app \
  --from-literal=STEWARD_APP_TOKEN="$(openssl rand -base64 32)"

# Model credential, steward pod only. It must match model.auth in config.yaml.
# oauth: a token from `claude setup-token` (Claude subscription).
kubectl -n steward create secret generic steward-model \
  --from-literal=CLAUDE_CODE_OAUTH_TOKEN='<token>'
# or api_key:
#   --from-literal=ANTHROPIC_API_KEY='<key>'

# My email addresses: the agent recognises my own mail and notifications, and reply drafting matches To/Cc and @-tags.
# Both pods; the gateway needs it (and refuses to start without it) while drafts.enabled is on.
# Kept out of Git because this repo is public. The name lives in config.yaml (owner.name).
kubectl -n steward create secret generic steward-owner \
  --from-literal=STEWARD_OWNER_EMAILS='<work address>,<personal address>'

# Google (gateway only): run the steward repo's consent helper on a laptop. Scopes are read-only, plus gmail.compose
# for reply drafts and calendar.events.owned for time blocks. It prints the exact command, reading the refresh token from
# a file so it never lands in shell history (to replace an existing Secret, add
# `--dry-run=client -o yaml | kubectl apply -f -`):
#   pnpm --filter @steward/gateway auth:google
kubectl -n steward create secret generic gateway-google \
  --from-literal=GOOGLE_CLIENT_ID='<client id>' \
  --from-literal=GOOGLE_CLIENT_SECRET='<client secret>' \
  --from-file=GOOGLE_REFRESH_TOKEN=./google-refresh-token

# Atlas (both pods for the address, gateway only for the sign-in). Kept out of Git: this repo is public. The sign-in comes
# from the steward repo's helper on a laptop, which writes atlas-credential.json (mode 0600):
#   ATLAS_URL='<address>' pnpm --filter @steward/gateway auth:atlas
kubectl -n steward create secret generic steward-atlas --from-literal=STEWARD_ATLAS_URL='<address>'
kubectl -n steward create secret generic gateway-atlas --from-file=ATLAS_CREDENTIAL=./atlas-credential.json

# App login (steward pod only): the username and password for the sign-in screen. Set both keys or neither; one alone stops
# the app at startup. Changing either signs every device out. Read the values from stdin so they stay out of shell history:
#   read -r STEWARD_APP_USERNAME; read -rs STEWARD_APP_PASSWORD
kubectl -n steward create secret generic steward-login \
  --from-literal=STEWARD_APP_USERNAME="$STEWARD_APP_USERNAME" \
  --from-literal=STEWARD_APP_PASSWORD="$STEWARD_APP_PASSWORD"

# Web push keys (gateway only). Generate once; changing them invalidates every device's subscription.
#   pnpm --filter @steward/gateway exec web-push generate-vapid-keys --json
kubectl -n steward create secret generic gateway-vapid \
  --from-literal=VAPID_PUBLIC_KEY='<publicKey>' \
  --from-literal=VAPID_PRIVATE_KEY='<privateKey>' \
  --from-literal=VAPID_SUBJECT='mailto:<my address>'
```

Until all of them exist, `/readyz` fails and names the missing settings (never the values), so the pod stays unready.
`steward-app` is needed only while `timeBlocks.enabled` or `atlas.enabled` is on, and `steward-atlas` and `gateway-atlas`
only while `atlas.enabled` is on. `steward-login` is optional: without it the app opens to anyone on the tailnet.

DNS (by hand): A record `steward.casperdamen.eu` → `100.80.102.19` at TransIP.

## Switching the model auth mode

1. Set `model.auth` in `config.yaml` (`oauth` or `api_key`). Bump `steward/config-hash` on both Deployments.
2. Replace `steward-model` with the matching variable.
3. Merge. Both pods restart, and the gateway rebuilds the proxy allowlist:
   - `api_key`: `api.anthropic.com`
   - `oauth`: `api.anthropic.com` and `platform.claude.com`

Anthropic's terms say products built on the Agent SDK should use API keys, not subscription logins. `oauth` is a
deliberate choice for a single-user tool, and `api_key` is the fallback.

## Reply drafts

Turn off: set `drafts.enabled: false` in `config.yaml` and bump `steward/config-hash` on both Deployments. Drafts
already in Gmail stay as ordinary drafts.

Check edit detection against real drafts (prints thread IDs and match/differs/gone/error, no mail content):

```bash
kubectl -n steward exec deploy/gateway -- node dist/cli/check-drafts.js
```

## Time blocks

steward can keep private, busy events in my calendar for tasks with "Block time" on. The gateway refuses changes to any
event it didn't create, and any that would notify someone.

Turn on: create `steward-app`, replace `gateway-google` after a new `auth:google` sign-in, set `timeBlocks.enabled: true`
in `config.yaml` and bump `steward/config-hash` on both Deployments.

Turn off: first use "Remove all future blocks" in the app's Settings, then set `enabled: false` and bump both hashes.

## Atlas sync

steward can bring my Atlas tasks (Personal Tasks and project tasks assigned to me) into the Tasks page and send my edits
back. A change to a project board, which the team sees, happens only as the direct result of my save in the app. The agent
has no Atlas tool. Details: the steward repo's `apps/steward/README.md`, "Atlas sync".

Turn on: create `steward-atlas` and `gateway-atlas` (above), set `atlas.enabled: true` in `config.yaml` and bump
`steward/config-hash` on both Deployments.

Turn off: set `enabled: false` and bump both hashes. Imported tasks stay in steward. To end steward's access in Atlas
itself, remove it under Settings, Connected apps.

A new sign-in replaces `gateway-atlas` (add `--dry-run=client -o yaml | kubectl apply -f -`), then restart the gateway:
the gateway keeps rotated tokens in its database and takes a changed Secret over them.

## Operating

```bash
kubectl -n steward logs deploy/steward -c netpol-gate   # how long policy took to apply
kubectl -n steward logs deploy/steward                  # brief, conflict, drafting and retention runs
kubectl -n steward logs deploy/gateway                  # readiness, refused egress
kubectl -n steward exec deploy/gateway -- node -e \
  "const d=require('better-sqlite3')('/data/gateway.db',{readonly:true});console.table(d.prepare('SELECT ts,kind,tool,decision,reason FROM audit_log ORDER BY id DESC LIMIT 20').all())"
```

Notifications: enable them per device in the app's Settings. On iPhone, add the app to the Home Screen first
(iOS 16.4 or later).
