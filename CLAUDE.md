# homelab-k3s

GitOps repo for the single-node homelab k3s cluster, synced by ArgoCD via `clusters/homelab/root.yaml` (app-of-apps over `apps/`).
Layout and everyday commands are in `README.md`.

## Agent sandboxes project
Read `docs/agent-sandboxes.md` first: status table, decisions (D1–D35), per-phase notes and the **Outstanding** list at the bottom.
The original brief is `docs/agent-sandbox-handoff.md`. Phases 0–5 are done. The remaining work is the Outstanding list plus Phases 6–7.
Keep the status, decisions and outstanding sections up to date as work lands.

## Guardrails (from the brief)
- Platform changes go through Git and Argo, not `kubectl apply`. Ad-hoc kubectl is fine for debugging and pairing.
- Ask before restarting k3s, changing the CNI, touching host networking or the firewall, or deleting anything, sandbox pods included.
- No secrets in Git. Secrets are created by hand: `claude-auth`, `tailscale-auth`, `github-auth` in namespace `agents`.
- Sandboxes never get cluster credentials, the container runtime socket, or hostPath mounts.
- Pin every version.
- `sudo` needs a password. Hand host-level commands to the user to run in their own SSH session (the `!` prefix has no TTY).

## Gotchas
- A standalone Sandbox does not roll its pod when the spec changes. The `roll-sandboxes` PostSync hook (`platform/agents/ops`) recreates changed sandbox pods after each Argo sync; that ends running agent sessions. `scripts/restart-sandbox.sh <project>` is for manual restarts.
- NetworkPolicy takes effect a few seconds after a pod starts. Sandboxes wait on `netpol-gate`. `tests/netcheck.sh` checks isolation.
- Pair clients with `scripts/pair.sh <project> <label>` and scan from inside the T3 app. The iPhone camera opens the link in the browser, which uses up the one-time token.
- Infra repos live in the GitHub org `cicdamen-infra` (out of reach of the sandbox PAT, D31). The T3 fork is `cicdamen-infra/t3code`. `main` mirrors upstream. Build files and CI live on `custom`, which is the default branch. Images: `ghcr.io/cicdamen-infra/t3-agent:custom-<sha>` plus moving tag `custom`. This repo pins `custom` by digest and Renovate opens a PR when it moves; `scripts/bump-image.sh` is the manual fallback.
