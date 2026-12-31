# homelab-k3s

GitOps repo for the homelab k3s cluster (a single node, `homelab`). Argo CD syncs everything under `apps/` through an
app-of-apps root. Changes go through Git. Use ad-hoc `kubectl` only for debugging and pairing.

Anything in the cluster that is not a secret, pairing state or workspace data comes from a file here, so the cluster
can be rebuilt from Git and every change is a commit. How to rebuild, and what Git does not hold: [docs/rebuild.md](docs/rebuild.md).

## How it fits together

```
clusters/homelab/root.yaml     applied once by hand; points Argo at apps/
        │
        ▼
apps/<component>.yaml          one Argo Application per component (syncs, prunes and fails on its own)
        │
        ▼
platform/<component>/          cluster infrastructure
workloads/<app>/               personal apps
```

There are three layers:

- **`clusters/homelab/root.yaml`** is the only thing applied by hand (`kubectl apply`, once, at bootstrap). It is
  itself an Argo Application, called `root`, that watches `apps/`.
- **`apps/`** holds only pointers: one small Application per component that says "sync folder X into namespace Y".
  Adding a file here adds a component to the cluster. Deleting it removes the component (`prune: true`). Each
  component then syncs, shows health and fails on its own in the Argo UI, instead of being one big Application that
  breaks as a whole.
- **`platform/` and `workloads/`** hold the actual manifests (Kustomize) that those Applications point at.

### Why `platform/` and `workloads/` are separate

Argo treats both folders the same way: same project, same sync policy, no ordering between them. The split exists for
the people reading and changing the repo, because the two kinds of component carry different risks:

| | `platform/` | `workloads/` |
|---|---|---|
| What | Cluster infrastructure that other things depend on: Argo CD, ingress, runtime classes, storage, the sandbox controller, the coding-agent sandboxes | Apps you use directly: padel-booker, steward, homelab-dashboard, archsmith |
| If it breaks | Other components break too, or you lose access (Argo, Traefik), or isolation weakens (gVisor, sandbox NetworkPolicy) | Only that app is affected |
| How to change it | Carefully. Several guardrails in `CLAUDE.md` apply (networking, k3s, sandbox security) | Freely. Each app is self-contained in its own namespace |

The test for a new component: if other components would break or become less safe without it, it goes in
`platform/`. If it is something you use and nothing else depends on it, it goes in `workloads/`.

To add a component: create its folder under `platform/` or `workloads/` with a `kustomization.yaml` and a
`README.md`, add an Application in `apps/`, and add a row to the table below.

## Components

Each folder has its own README with what is in it, why, and how to operate it.

| Path | What |
|---|---|
| [`platform/argocd/`](platform/argocd/README.md) | Argo CD itself (vendored install manifest), tailnet-only UI at `argocd.casperdamen.eu`. |
| [`platform/traefik/`](platform/traefik/README.md) | k3s's bundled Traefik: listens only on the Tailscale IP, Let's Encrypt via TransIP DNS-01. |
| [`platform/gvisor/`](platform/gvisor/README.md) | `gvisor` RuntimeClass for running untrusted code in a user-space kernel. |
| [`platform/storage/`](platform/storage/README.md) | `local-path-retain` StorageClass: disks that survive deleting their PVC. |
| [`platform/agent-sandbox/`](platform/agent-sandbox/README.md) | agent-sandbox controller and CRDs (vendored release), providing the `Sandbox` resource. |
| [`platform/coding-agents/`](platform/coding-agents/README.md) | The coding agent sandboxes: namespace, isolation rules, one Sandbox per project. |
| [`platform/coding-agents/ops/`](platform/coding-agents/ops/README.md) | Operator jobs: automatic sandbox restarts and 1-hour GitHub tokens. |
| [`workloads/padel-booker/`](workloads/padel-booker/README.md) | Nightly padel court booker with a tailnet-only web UI. |
| [`workloads/steward/`](workloads/steward/README.md) | Personal assistant (what's next, morning brief), with a tailnet-only PWA and a credential-holding gateway. |
| [`workloads/homelab-dashboard/`](workloads/homelab-dashboard/README.md) | Read-only homelab status page at `dashboard.casperdamen.eu`, tailnet only. |
| [`workloads/archsmith/`](workloads/archsmith/README.md) | Architecture diagram studio at `archsmith.casperdamen.eu`, tailnet only, installable as an app. |
| [`hosts/homelab/`](hosts/homelab/README.md) | Setup on the node itself that needs `sudo` (gVisor install, the SMART export for homelab-dashboard). |
| [`scripts/`](scripts/README.md) | Operator helpers: pairing, restarts, image and controller bumps. |
| [`tests/`](tests/README.md) | `netcheck.sh`: proves sandbox network isolation holds. |
| [`docs/rebuild.md`](docs/rebuild.md) | Rebuilding the cluster on a new server: prerequisites, what is not in Git, step by step. |
| [`docs/`](docs/agent-sandboxes.md) | Agent sandboxes plan: status, decisions, outstanding work. The original brief is `docs/agent-sandbox-handoff.md`. |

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
- **Door:** Traefik ([platform/traefik](platform/traefik/README.md)) is the only way in from outside the cluster and
  listens on the Tailscale IP only.
- **Lock:** the `tailscale-only` Middleware ([platform/argocd](platform/argocd/README.md)) rejects anything that is
  not from a tailnet address, in case a listener is ever opened elsewhere by mistake.
- **Login:** Argo CD's own admin login; anonymous access is off.
- **Certificate:** Let's Encrypt through TransIP's DNS API (DNS-01), so no inbound internet access is needed.
- **Agent sandboxes** do not go through Traefik: each has its own Tailscale sidecar and tailnet name
  ([platform/coding-agents](platform/coding-agents/README.md)).

## Secrets

Secrets are never stored in Git; they are created by hand. Each component README lists its own:

- `argocd`: `argocd-secret`, `argocd-notifications-secret` ([platform/argocd](platform/argocd/README.md))
- `coding-agents`: `claude-auth`, `tailscale-auth`; `coding-agents-ops`: `github-app` ([platform/coding-agents](platform/coding-agents/README.md#secrets-by-hand-not-in-git))
- `padel-booker`: `padel-booker` ([workloads/padel-booker](workloads/padel-booker/README.md#secret-by-hand-not-in-git))
- `steward`: `steward-caller`, `steward-model`, `gateway-google`, `gateway-vapid` ([workloads/steward](workloads/steward/README.md#secrets-by-hand-not-in-git))
- `archsmith`: `archsmith-model`, `archsmith-login` ([workloads/archsmith](workloads/archsmith/README.md#secrets-by-hand-not-in-git))
- Host files: the TransIP API key in `/etc/traefik` ([platform/traefik](platform/traefik/README.md))

## Dependency updates

Renovate (`renovate.json`) opens digest PRs for the sandbox, Tailscale, padel-booker, homelab-dashboard, steward and archsmith images,
and lists new agent-sandbox releases on the Dependency Dashboard without a PR. Merging an image PR that touches the sandboxes
restarts their pods and ends running agent sessions.
