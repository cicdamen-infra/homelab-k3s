# platform/coding-agents — coding agent sandboxes

The `coding-agents` namespace and everything the agent environments run in: one long-lived Sandbox per project, each a
gVisor pod with T3 Code, Claude Code and a Tailscale sidecar. Design, decisions (D1–D47) and outstanding work are in
[docs/agent-sandboxes.md](../../docs/agent-sandboxes.md).

| Path | What |
|---|---|
| `namespace.yaml`, `namespace-transformer.yaml` | The `coding-agents` namespace, and the default namespace for everything here except `ops/`. |
| `resourcequota.yaml`, `limitrange.yaml` | Sized for the N97 node (4 cores, 11 GiB): about two sandboxes at once. |
| `networkpolicy.yaml` | No inbound traffic. Outbound only DNS, internet TCP 443 and Tailscale (UDP 41641, 3478). Pods, services, LAN, tailnet and link-local ranges are excluded. |
| `tailscale-serve-config.yaml` | `tailscale serve`: `https://<host>.<tailnet>.ts.net` proxies to T3 on loopback `:3773`. |
| `gh-wrapper.sh` | ConfigMap `github-gh`: `gh` wrapper and git credential helper. Reads the 1-hour GitHub App tokens from `/run/github`: `token-infra` for `cicdamen-infra` (D39), `token` for everything else (D37). For T3's own GitHub calls it also presents them as two `gh` accounts, `cicdamen-agent` and `cicdamen-agent-infra`; the t3 start command seeds T3's rule mapping owner `cicdamen-infra` to the second (D50). |
| `sandbox-profile.sh` | ConfigMap `sandbox-profile`: restores the pod's `PATH` in login shells, so `gh` stays the wrapper (D38). |
| `cleanup.sh`, `cleanup-skill.md` | ConfigMap `sandbox-cleanup`: the `sandbox-cleanup` Claude Code skill, mounted at `/opt/claude-skills/sandbox-cleanup` and symlinked to `~/.claude/skills/sandbox-cleanup` at startup (D40, D47). Ask an agent to "clean up the sandbox": it reports usage against the `/tmp` and `/cache` limits, lists finished session temp dirs, dead git writes and caches, and deletes only what you approve. |
| `claude-managed-settings.json` | ConfigMap `claude-managed-settings`: Claude Code managed settings, mounted at `/etc/claude-code/managed-settings.json` (D44). Turns off the `Co-Authored-By` commit trailer and the PR attribution line. Managed settings load whatever settings sources T3 passes, and agents cannot override them. |
| `sandboxes/base/` | Shared Sandbox definition and the pinned images (`t3-agent`, `tailscale`, by digest). |
| `sandboxes/<project>/` | One overlay per sandbox: name suffix, project label, disk and memory size. |
| `ops/` | Operator jobs in `coding-agents-ops`: automatic sandbox restarts and GitHub token minting. See [ops/README.md](ops/README.md). |

## The sandbox pod

- **`netpol-gate`** (init): NetworkPolicy takes effect a few seconds after a pod starts. The gate blocks startup until
  the Kubernetes API and the LAN are verifiably unreachable, and fails the pod after ~2 minutes.
- **`tailscale`** (native sidecar): joins the tailnet as `coding-agent-<project>` and serves T3 over HTTPS. The only way in.
- **`t3`**: T3 Code server with Claude Code. `HOME`, repos (`/workspace/projects/<repo>`) and T3 state live on the
  workspace PVC. GitHub access goes through the `gh` wrapper, which is also git's credential helper. Agents can
  push branches and open PRs on the `cicdamen-infra` repos selected on the App installation; merging needs your
  approval (D39, D41). Commits are authored as `Casper Damen` with the GitHub noreply address (D49).
- **Disks:** `workspace-<sandbox>` (repos, HOME, `.t3`) and the Tailscale state, both `local-path-retain`.
- **Never:** cluster credentials, the container runtime socket, hostPath mounts.

## Sandboxes

**Naming (D46):** coding sandboxes are `coding-agent-<scope>` in namespace `coding-agents`, operator jobs in
`coding-agents-ops`. Assistant agents (e.g. steward) are workloads with their own namespace, never here: they hold
different credentials, and a namespace is the boundary for Secrets, quota and network policy.

`coding-agent-personal` holds all personal (CICDamen) repos, one directory per repo under `/workspace/projects`, each a
project in the T3 app. T3's clone and add-project pickers start in `/workspace/projects/` (setting "Add project base
directory", seeded at startup when empty, D45). Never delete `/workspace/projects` itself: T3 starts every process
there, so the provider stops responding until the folder is back. Separate sandboxes are for work/client repos that should not share a token or blast radius.

**New sandbox:** copy `sandboxes/personal` to `sandboxes/<scope>`, change `nameSuffix` and the project label, add it to
`kustomization.yaml`, then commit. The tailnet hostname follows the pod name.

## Everyday commands

```sh
scripts/pair.sh personal iphone-app             # pair a T3 client with coding-agent-personal (scan from inside the app)
scripts/restart-sandbox.sh personal             # manual restart (spec changes roll out automatically via ops/)
kubectl -n coding-agents-ops logs job/roll-sandboxes   # what the last automatic restart did
tests/netcheck.sh                               # verify isolation (only internet :443 reachable)
kubectl -n coding-agents get sandbox,pods,pvc
```

Scan the pairing QR from inside the T3 app. The iPhone camera opens the link in the browser, which uses up the
one-time token.

## New image

CI in `cicdamen-infra/t3-agent` (Dockerfile around the upstream T3 release) pushes
`ghcr.io/cicdamen-infra/t3-agent:<t3 version>-<sha12>` and moves the tag `main` to it. `sandboxes/base` pins `main`
by digest, so Renovate opens a PR here when the tag moves. Merging it makes Argo sync, and the `roll-sandboxes` hook
restarts the sandbox pods. That ends running agent sessions, so merge when no long task is running.
To pin a specific build by hand, use `scripts/bump-image.sh [tag]`.

## Secrets (by hand, not in Git)

| Secret | Namespace | Keys |
|---|---|---|
| `claude-auth` | `coding-agents` | `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`) |
| `tailscale-auth` | `coding-agents` | `TS_AUTHKEY` (tagged `tag:coding-agent`, reusable, pre-approved, not ephemeral; D46) |
| `github-app` | `coding-agents-ops` | `client-id`, `installation-id`, `infra-installation-id` (optional, D39), `private-key.pem`; setup in [docs/agent-sandboxes.md](../../docs/agent-sandboxes.md#github-app-setup-d37) |

`coding-agents/github-token` is not created by hand: the `github-token` CronJob in `ops/` writes it every 20 minutes.
