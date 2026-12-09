# homelab-k3s

GitOps repo for the homelab k3s cluster (a single node, `homelab`). ArgoCD syncs everything under
`apps/` through an app-of-apps root. Changes go through Git. Use ad-hoc `kubectl` only for debugging and pairing.

## What's in this repo and why

Argo CD watches this repo and makes the cluster match it. Anything in the cluster that is not a secret, pairing state
or workspace data should come from a file here, so the cluster can be rebuilt from Git and every change is a commit.

| Path | What it contains | Why it is here |
|---|---|---|
| `clusters/homelab/` | `root.yaml`: the one Argo Application applied by hand (`kubectl apply -f clusters/homelab/root.yaml`). | Bootstrap. It points Argo at `apps/`; after that Argo manages everything else itself ("app of apps"). |
| `apps/` | One small Argo `Application` per component, each pointing at a folder under `platform/`. | Lets each component sync, prune and fail on its own, and shows up as separate apps in the Argo UI. |
| `platform/argocd/` | Argo CD itself: the pinned upstream install manifest in `vendor/`, `server.insecure` for Traefik, and the tailnet-only Ingress for `argocd.casperdamen.eu`. | Argo manages its own install (`apps/argocd.yaml`), so upgrades and UI exposure are commits. `root.yaml` and the Secrets stay manual; pruning is off so a bad commit cannot delete Argo's components. |
| `platform/traefik/` | The `HelmChartConfig` for k3s's bundled Traefik: host network, listening only on the Tailscale IP (80/443) and loopback (ping, metrics); Let's Encrypt via TransIP DNS-01. | Ingress is tailnet-only: nothing listens on the LAN or public addresses, and Traefik sees real client IPs so allowlists work. The TransIP API key stays a hand-made file on the host (`/etc/traefik`). |
| `platform/gvisor/` | `gvisor` RuntimeClass (handler `runsc`). | Lets pods ask for the gVisor sandbox runtime with `runtimeClassName: gvisor`. The runtime itself is installed on the host (`hosts/homelab/`). |
| `platform/agent-sandbox/` | The [agent-sandbox](https://github.com/kubernetes-sigs/agent-sandbox) controller: a pinned release manifest copied into `vendor/`. | Provides the `Sandbox` resource (a long-lived pod plus its disks) that each agent environment is built from. See *Vendored manifest* below. |
| `platform/storage/` | `local-path-retain` StorageClass. | Workspace disks that survive deleting a Sandbox: the data stays on the node until removed by hand. |
| `platform/agents/` | The `agents` namespace with its quota, limits, network policies, the Tailscale serve config, and the Sandboxes: `sandboxes/base` (shared definition) plus one overlay per environment (`sandboxes/personal`). | Everything the agent environments run in, including the isolation rules (only internet port 443 out, nothing in the cluster or LAN reachable). |
| `platform/agents/ops/` | Operator jobs with minimal RBAC, in namespace `agents-ops`: the `roll-sandboxes` Argo PostSync Job and the `github-token` CronJob. | The sandbox controller does not restart pods when a Sandbox changes; `roll-sandboxes` does it after each sync. `github-token` gives sandboxes 1-hour GitHub tokens while the App key stays out of their reach. See its README. |
| `workloads/padel-booker/` | Padel court booker: booking API Deployment, nightly CronJob, booking request, network policies. | Personal apps live under `workloads/`, one folder and one `apps/` entry each. Image built in its own repo, pinned by digest, bumped by Renovate. |
| `hosts/homelab/` | Scripts and notes for setup on the node itself (gVisor install). | Things Kubernetes cannot do for itself and that need `sudo`. Kept here so they are pinned and repeatable. |
| `scripts/` | Operator helpers: `pair.sh` (pair a T3 client), `restart-sandbox.sh` (manual restart), `bump-image.sh` (pin a sandbox image build by digest by hand; normally Renovate does it), `update-agent-sandbox.sh` (upgrade the vendored controller release). | Day-to-day tasks that are not cluster state. |
| `tests/` | `netcheck.sh` + pod: probes what a sandbox can and cannot reach. | Proof that the isolation actually holds; re-run after network or policy changes. |
| `docs/` | `agent-sandboxes.md` (living plan: status, decisions D1–D31, notes, outstanding work) and the original brief. | Why things are the way they are. |

### Vendored manifest (`platform/agent-sandbox/vendor/`)

`sandbox-with-extensions-<version>.yaml` is the controller's official release file, copied unchanged (sha256 in the
kustomization). It is ~9,000 lines, but almost all of that is generated schema, not configuration: the four
CustomResourceDefinitions (Sandbox, SandboxTemplate, SandboxClaim, SandboxWarmPool) embed the complete OpenAPI
schema of a Kubernetes pod spec, with descriptions for every field, so the API server can validate them. Sandbox
and SandboxTemplate are ~4,200 lines each. The controller itself (namespace, service account, RBAC, Service,
Deployment) is ~240 lines.

It is copied into the repo rather than referenced by URL so the version cannot change underneath us, Argo does not
depend on GitHub release downloads, and an upgrade shows up as a reviewable diff. Do not edit it by hand.

**Keeping up:** not every release matters (most change warm pools, claims, the router or SDKs, which we don't use),
but security and bug fixes do. Renovate lists new releases on the homelab-k3s Dependency Dashboard without opening a
PR. To upgrade: `scripts/update-agent-sandbox.sh v1.x.y` downloads the file, records its sha256, updates the
kustomization and prints what changed (images, objects, CRD line counts). Review, commit, push.

**CRD safety:** deleting a CRD deletes every object of that kind, so every Sandbox. The kustomization marks the CRDs
`Prune=false,Delete=false` for Argo, so they survive even if they disappear from the manifest.

## How you reach the cluster

Everything is reachable only from devices on the tailnet (Mac, iPhone). Nothing on the cluster answers on the home LAN
or the internet.

```
Mac / iPhone (Tailscale on)
   │  https://argocd.casperdamen.eu
   │  DNS (TransIP) → 100.80.102.19, the homelab's Tailscale IP; only routable inside the tailnet
   ▼
Traefik on the homelab, listening only on 100.80.102.19:80/443
   │  allowlist: source must be a tailnet address (100.64.0.0/10)
   ▼
Argo CD UI (argocd-server)
```

- **Name:** `argocd.casperdamen.eu` is an ordinary public DNS record at TransIP. Anyone can look it up, but the
  address it points to only exists inside the tailnet.
- **Door:** Traefik (`platform/traefik/`) is the only way in from outside the cluster and listens on the Tailscale
  IP only. A LAN device without Tailscale gets "connection refused".
- **Lock:** the `tailscale-only` Middleware (`platform/argocd/`) rejects anything that is not from a tailnet address,
  in case a listener is ever opened elsewhere by mistake.
- **Login:** Argo CD's own admin login; anonymous access is off.
- **Certificate:** Traefik gets a Let's Encrypt certificate by proving it controls the domain through TransIP's DNS
  API (DNS-01), so no inbound internet access is needed, also not for renewal.
- **Agent sandboxes** do not go through Traefik: each has its own Tailscale sidecar and tailnet name (see below).

## Agent sandboxes: everyday commands

```sh
scripts/pair.sh personal iphone-app   # pair a T3 client with agent-personal (scan from inside the app)
scripts/restart-sandbox.sh personal   # manual restart (spec changes roll out automatically via platform/agents/ops)
kubectl -n agents-ops logs job/roll-sandboxes   # what the last automatic restart did
tests/netcheck.sh                     # verify isolation (only internet :443 reachable)
kubectl -n agents get sandbox,pods,pvc
```

**Sandboxes:** `agent-personal` holds all personal (CICDamen) repos, one directory per repo under
`/workspace/projects`, each a project in the T3 app. Separate sandboxes are for work/client repos that should not
share a token or blast radius.

**New sandbox:** copy `platform/agents/sandboxes/personal` to `sandboxes/<name>`, change `nameSuffix` and the
project label, add it to `platform/agents/kustomization.yaml`, then commit. The tailnet hostname follows the pod name.

**New image:** CI in `cicdamen-infra/t3-agent` (Dockerfile around the upstream T3 release) pushes
`ghcr.io/cicdamen-infra/t3-agent:<t3 version>-<sha>` and moves the tag `main` to it. This repo pins `main` by digest,
so Renovate opens a PR here when the tag moves.
Merging it makes Argo sync, and the `roll-sandboxes` hook restarts the sandbox pods. That ends running agent sessions,
so merge when no long task is running. To pin a specific build by hand, use `scripts/bump-image.sh [tag]`.

## Secrets

Secrets are never stored in Git. Create them by hand in `agents`: `claude-auth` (`CLAUDE_CODE_OAUTH_TOKEN`)
and `tailscale-auth` (`TS_AUTHKEY`). GitHub access comes from a GitHub App: its key is Secret `github-app` in
`agents-ops`, and the `github-token` CronJob there writes a 1-hour token to `agents/github-token` every 20 min (git
and `gh` use it through a `gh` wrapper). See `docs/agent-sandboxes.md` (D37).
