# homelab-k3s

GitOps repo for the homelab k3s cluster (a single node, `homelab`). ArgoCD syncs everything under
`apps/` through an app-of-apps root. Changes go through Git. Use ad-hoc `kubectl` only for debugging and pairing.

## Layout

| Path | What |
|---|---|
| `clusters/homelab/root.yaml` | Argo root Application, bootstrapped once with `kubectl apply -f clusters/homelab/root.yaml` |
| `apps/` | One Argo Application per component |
| `platform/gvisor/` | `gvisor` RuntimeClass (handler `runsc`) |
| `platform/agent-sandbox/` | kubernetes-sigs/agent-sandbox controller, a vendored pinned release |
| `platform/storage/` | `local-path-retain` StorageClass |
| `platform/agents/` | `agents` namespace, quota, network policies, per-project Sandboxes (`sandboxes/base` plus one overlay per project) |
| `hosts/homelab/` | Node-level setup that needs sudo (gVisor install) |
| `scripts/` | Operator tools: `pair.sh`, `restart-sandbox.sh` |
| `tests/` | `netcheck.sh`: checks sandbox network isolation |
| `docs/agent-sandboxes.md` | Plan, decisions, and per-phase notes for the agent sandboxes |

## Agent sandboxes: everyday commands

```sh
scripts/pair.sh personal iphone-app   # pair a T3 client with agent-personal (scan from inside the app)
scripts/restart-sandbox.sh personal   # pick up Sandbox spec/image changes (pods don't roll by themselves)
tests/netcheck.sh                     # verify isolation (only internet :443 reachable)
kubectl -n agents get sandbox,pods,pvc
```

**Sandboxes:** `agent-personal` holds all personal (CICDamen) repos, one directory per repo under
`/workspace/projects`, each a project in the T3 app. Separate sandboxes are for work/client repos that should not
share a token or blast radius.

**New sandbox:** copy `platform/agents/sandboxes/personal` to `sandboxes/<name>`, change `nameSuffix` and the
project label, add it to `platform/agents/kustomization.yaml`, then commit. The tailnet hostname follows the pod name.

**New image:** CI in the fork (`cicdamen-infra/t3code`, branch `custom`) pushes `ghcr.io/cicdamen/t3-agent:<ref>-<sha>`.
Update the `digest` (pin by digest, not tag) in `platform/agents/sandboxes/base/kustomization.yaml`, or in a project overlay, commit, wait for
Argo to sync, then run `scripts/restart-sandbox.sh <project>`.

## Secrets

Secrets are never stored in Git. Create them by hand in `agents`: `claude-auth` (`CLAUDE_CODE_OAUTH_TOKEN`),
`tailscale-auth` (`TS_AUTHKEY`), and `github-auth` (`GH_TOKEN`; git over HTTPS uses it via `gh auth git-credential`). See `docs/agent-sandboxes.md`.
