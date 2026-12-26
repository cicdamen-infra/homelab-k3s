# homelab-k3s

GitOps repo for the single-node homelab k3s cluster, synced by ArgoCD via `clusters/homelab/root.yaml` (app-of-apps over `apps/`).
Layout is in `README.md`; each component folder has its own `README.md` with its files, operations and secrets. Keep it current when changing that folder.

## Agent sandboxes project
Read `docs/agent-sandboxes.md` first: status table, decisions (D1–D46), per-phase notes and the **Outstanding** list at the bottom.
The original brief is `docs/agent-sandbox-handoff.md`. Phases 0–5 are done. The remaining work is the Outstanding list plus Phases 6–7.
Keep the status, decisions and outstanding sections up to date as work lands.

## Guardrails (from the brief)
- Platform changes go through Git and Argo, not `kubectl apply`. Ad-hoc kubectl is fine for debugging and pairing.
- Ask before restarting k3s, changing the CNI, touching host networking or the firewall, or deleting anything, sandbox pods included.
- No secrets in Git. Secrets are created by hand: `claude-auth`, `tailscale-auth` in namespace `coding-agents`, `github-app` (GitHub App key) in `coding-agents-ops` (and in the legacy `agents`/`agents-ops` until the D46 cutover). `dashboard-login` (dashboard username and password) in `homelab-dashboard`. `coding-agents/github-token` is written by a CronJob (D37).
- Sandboxes never get cluster credentials, the container runtime socket, or hostPath mounts.
- Pin every version.
- `sudo` needs a password. Hand host-level commands to the user to run in their own SSH session (the `!` prefix has no TTY).

## Gotchas
- Coding sandboxes are `coding-agent-<scope>` in `platform/coding-agents` (namespace `coding-agents`, D46). `platform/agents` (`agent-personal`) is legacy and goes away after the cutover: change `platform/coding-agents`. Assistant agents (steward) are workloads in their own namespace.
- A standalone Sandbox does not roll its pod when the spec changes. The `roll-sandboxes` PostSync hook (`platform/coding-agents/ops`) recreates changed sandbox pods after each Argo sync; that ends running agent sessions. `scripts/restart-sandbox.sh <project>` is for manual restarts.
- NetworkPolicy takes effect a few seconds after a pod starts. Sandboxes wait on `netpol-gate`. `tests/netcheck.sh` checks isolation.
- Pair clients with `scripts/pair.sh <project> <label>` and scan from inside the T3 app. The iPhone camera opens the link in the browser, which uses up the one-time token.
- Ingress is tailnet-only: Traefik binds the Tailscale IP (`platform/traefik`), Argo CD is at `argocd.casperdamen.eu`. After a Traefik config change, if no new `helm-install-traefik` job runs, delete the old one. `acme.json` on the traefik PVC must be root-owned.
- Infra repos live in the GitHub org `cicdamen-infra`. Sandbox agents can push branches and open PRs on the repos selected on the App's `cicdamen-infra` installation (`homelab-k3s`, `homelab-dashboard`; `main` needs an approval, D39, D41); `t3-agent` stays out of their reach (D31): never select it. The sandbox image is built in `cicdamen-infra/t3-agent` from the upstream T3 release (no fork, D36). Images: `ghcr.io/cicdamen-infra/t3-agent:<t3 version>-<sha12>` plus moving tag `main`. This repo pins `main` by digest and Renovate opens a PR when it moves; `scripts/bump-image.sh` is the manual fallback.
