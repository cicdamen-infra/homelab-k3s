# Agent sandboxes on k3s — working plan

Living reference for the agent-sandbox project. Original brief: `docs/agent-sandbox-handoff.md`.
Repo: `~/homelab-k3s` (moved out of `~` on 2026-12-05; layout in README.md).
This file records discovery results, decisions, and deviations from the brief.

_Last updated: 2026-12-27 — D50 verified (T3's PR tool works on `cicdamen-infra`)_

## Goal (short)
Claude Code + T3 Code server in gVisor-isolated, long-lived per-project sandboxes on k3s,
reachable only over Tailscale from the iPhone (later Mac), everything platform-level via ArgoCD.

## Status
| Phase | State |
|---|---|
| 0 Discovery | ✅ done 2026-12-05 |
| 1 gVisor runtime | ✅ done 2026-12-05 — smoke test: dmesg "Starting gVisor...", kernel 4.19.0-gvisor |
| 2 agent-sandbox controller | ✅ done 2026-12-05 — v1.0.12 (now v1.0.13, D33), CRDs v1beta1, controller healthy |
| 3 Agent image | ✅ done 2026-12-05 — `ghcr.io/cicdamen-infra/t3-agent` (public), built in repo `cicdamen-infra/t3-agent` from the upstream T3 release (D36), pinned by digest |
| 4 Namespace, policies, template | ✅ done 2026-12-05 — isolation verified (incl. fail-closed netpol gate) |
| 5 Phone pairing | ✅ done 2026-12-05 — iPhone app paired, Claude thread + diff verified end to end |
| 6 Automation | in progress — auto-restart hook (D32) 2026-12-06; Renovate (D30) live in both repos 2026-12-07; GitHub App tokens (D37) 2026-12-08; agent PRs on `homelab-k3s` (D39) 2026-12-09; infra repos chosen on the App (D41) 2026-12-12 |
| 7 Mac | ✅ done 2026-12-07 — T3 desktop paired with `agent-personal` (label `mac`); pairing via `pair.sh` verified on the D34 image. Re-paired with `coding-agent-personal` 2026-12-27 (D46) |

## Phase 0 findings

### Host / cluster
- k3s v1.35.4+k3s1, containerd 2.2.3-k3s1, single node `homelab`, Ubuntu 24.04, kernel 6.8.
- Bare metal Intel N97, 4 cores, 11 GiB RAM (~7 GiB free), ~48 GB disk free.
- `/dev/kvm` present (VT-x), not a VM → Kata is a viable later upgrade.
- CNI flannel (vxlan); k3s default flags → embedded kube-router NetworkPolicy controller on.
- Pod CIDR 10.42.0.0/16, service CIDR 10.43.0.0/16 (k3s default).
- Other host networks: LAN 192.168.2.0/24 (br0), docker0 172.17.0.0/16, libvirt 192.168.122.0/24,
  Tailscale 100.80.102.19. LAN also has a public IPv6 /64; cluster is IPv4-only.
- No `runsc`; RuntimeClasses are only k3s defaults (crun, wasm*, nvidia).
- StorageClass `local-path` (default), reclaimPolicy **Delete**.
- No in-cluster registry, no Sealed Secrets/SOPS. Docker 29 on host. `gh` CLI not installed.
- `sudo` needs a password → host-level steps are run by Casper.

### ArgoCD / GitOps
- ArgoCD running, **no Applications yet**, only `default` AppProject.
- Single repo: `https://github.com/cicdamen-infra/homelab-k3s.git`, public, fetched by Argo without credentials (moved from `CICDamen` on 2026-12-06, D31; public since 2026-12-09).
- `.gitignore` ignores `/*` and whitelists tracked top-level dirs → every new dir must be whitelisted.

### Tailscale
- Tailscale 1.106.4 on host; tailnet: homelab, MacBook, iPhone, old coolify VM. No k8s operator.

### T3 Code fork (github.com/cicdamen-infra/t3code, was CICDamen/t3code) — dropped 2026-12-07 (D36), notes kept as history
- No local clone on host (inspection clone lives in session scratchpad only).
- Branches: `main` (mirror of upstream, was 290 commits behind on 2026-12-05),
  `custom` (custom branch; docs-only so far: CLAUDE.md, docs/agents),
  `feature/agents-overview` (~2.5k lines of real feature work).
- Toolchain: pnpm 12.14.0, **Node 26.13.1** (`engines`) — not Node 22 as the brief says.
- Server package `t3` in `apps/server`, bin `dist/bin.mjs`, built with `vp pack`.
  Also published upstream on npm (`t3`, latest 0.1.13; nightly tag) → fallback if fork build is blocked.
- `t3 serve --host --port (default 3773) --base-dir --no-browser`; `t3 pair` prints QR.
  Built-in `--tailscale-serve` / `pair --tailscale` expect a local tailscaled — we use a sidecar instead.
- Orchestration protocol **v2** (since 2026-10-02) on fork and upstream. `t3 pair` refuses mismatched
  protocol. Repo mobile app version 2.4.1. App Store app version: _to verify on phone_.

## Decisions
| # | Decision | Status |
|---|---|---|
| D1–D7 | As in the handoff brief (gVisor, agent-sandbox, per-project sandbox, Tailscale, GitOps boundary, OAuth token secret, fork-based T3) | agreed |
| D8 | Registry: GHCR, image built by GitHub Actions in the fork, tag `<branch>-<sha>` | proposed |
| D9 | GitOps layout: app-of-apps in `homelab-k3s` (see below); root app has no cascade finalizer | agreed 2026-12-05 |
| D10 | Sync fork `main` with upstream (fast-forward) before Phase 3 | done 2026-12-05 (main @ 6903ffa) |
| D11 | `local-path-retain` StorageClass for workspace PVCs (survive Sandbox deletion/prune) | agreed 2026-12-05 |
| D12 | Tailnet ACLs: tag sandboxes `tag:agent`, only Casper's devices → `tag:agent:443`, nothing from `tag:agent` outward | approved (part of Phase 4) |
| D13 | Agent image uses Node 26.13.1 (T3 requirement) instead of Node 22 | proposed |
| D15 | agent-sandbox pinned to `v1.0.12` (v1.0.13 was 2 days old), vendored manifest, Argo ServerSideApply | Phase 2 |
| D16 | *(superseded by D36)* Image build (Dockerfile in `sandbox/` + GH Actions workflow) lives on fork branch `custom`; `main` stays a pure upstream mirror. Workflow builds `custom` on push (`custom-<sha>`) and any ref on manual dispatch (default `main` → `main-<sha>`) | agreed 2026-12-05 |
| D17 | GHCR image `ghcr.io/cicdamen/t3-agent` is **public** (no secrets in image, no pull secret) | agreed 2026-12-05 |
| D18 | *(obsolete with D36)* All 30 upstream workflows disabled in the fork (2026-12-05). New workflows arriving via upstream sync start active → re-check after syncs | done |
| D19 | One shared image for all project sandboxes; projects differ only by PVC, Secrets, hostname. Each sandbox = its own environment in the T3 app, next to the Mac | agreed 2026-12-05 |
| D20 | Baked-in toolchains: Node 26 + pnpm (Next.js), Python 3 + uv (Python). Others: install in workspace or derived image | agreed 2026-12-05 |
| D21 | No `SandboxTemplate` for long-lived sandboxes: in v1.0.12 templates only feed SandboxClaims/WarmPools; a `Sandbox` carries its own podTemplate. Shared kustomize base `platform/agents/sandboxes/base` + one overlay per project (nameSuffix + TS_HOSTNAME patch) | Phase 4 |
| D22 | Egress: TCP 443 + UDP 41641/3478 to the internet; blocks all RFC1918, CGNAT 100.64/10, link-local (stricter than "cluster + LAN"). Side effect: Tailscale can't go direct to devices on the home LAN → relayed/hairpinned | Phase 4 |
| D23 | HOME=/workspace/home on the workspace PVC (Claude config, ~/.local tools, uv tools persist). Caches on emptyDir /cache | Phase 4 |
| D24 | Tailscale as native sidecar (initContainer restartPolicy Always), userspace, non-root, state on its own PVC, `tailscale serve` HTTPS 443 → 127.0.0.1:3773 | Phase 4 |
| D25 | Fail-closed `netpol-gate` init container: kube-router applies NetworkPolicy a few seconds after pod start (measured: first ~5 probes of a fresh pod reached k8s API + LAN). Sandbox startup waits until 10.43.0.1, node:6443 and the LAN router are unreachable; pod fails after ~2 min otherwise | 2026-12-05 |
| D26 | TS_HOSTNAME from the Downward API (pod name = Sandbox name), so overlays only set nameSuffix + project label | 2026-12-05 |
| D27 | One sandbox `agent-personal` for all personal CICDamen repos (repos in `/workspace/projects/<repo>`, one T3 project each), replacing `agent-test`. 50Gi workspace, 5Gi memory limit. Work/client repos get their own sandbox. The t3 container's `workingDir` is `/workspace/projects`, so new clones land there and not in HOME | 2026-12-06 |
| D28 | *(superseded by D37)* `github-auth`: fine-grained PAT, owner CICDamen, **all repositories**; Contents/PRs/Issues/Workflows RW, Actions + Commit statuses R; no Administration/Secrets. 1-year expiry. Covers only the personal account — infra repos are in a separate org (D31). Later: GitHub App for short-lived tokens | 2026-12-06 |
| D29 | git uses gh's token through `GIT_CONFIG_*` env (`credential.https://github.com.helper=!gh auth git-credential`) — no `~/.gitconfig` writes, no image change | 2026-12-06 |
| D30 | Tool updates in three layers: image (T3, Claude Code, node, gh, uv… — pin bumps via Renovate PRs on fork + this repo), per-project via `mise` (`.mise.toml` in repo, installs into HOME on the PVC), ad hoc user-space installs (`~/.local/bin`, `NPM_CONFIG_PREFIX` on PVC) | agreed 2026-12-06; mise in image + shims on PATH, Renovate configs in both repos |
| D31 | *(partly superseded by D39 for `homelab-k3s`)* `homelab-k3s` and the image source (`t3code` fork, now `t3-agent`, D36) live in org `cicdamen-infra`: the sandbox PAT (owner CICDamen) cannot push to the GitOps repo or the image source, so an agent cannot change the cluster via Argo or the image via CI. Never grant agent tokens access to that org. Image pins move to digests at the next build | 2026-12-06 |
| D32 | Auto-restart: Argo PostSync Job `roll-sandboxes` in namespace `agents-ops` recreates a sandbox pod when it is older than Argo's last write to its Sandbox (managedFields time). Minimal Role in `agents` (sandboxes get/list, pods get/list/delete). Reuses the t3-agent image. Opt-out label `agents.homelab/auto-restart=false`. Restarts end running agent sessions | 2026-12-06 |
| D34 | *(lost with D36; accepted risk 2026-12-08)* No pairing tokens in pod logs: fork patch `T3_HEADLESS_PAIRING=off` (set in `sandbox.yaml`) makes `t3 serve` issue and print no startup token, as when T3's own background service runs it. Pairing only via `scripts/pair.sh` (`t3 pair` over `kubectl exec`, 10-min token, printed only to the operator's terminal). Fork changes are listed in the fork's `sandbox/README.md` | 2026-12-07 |
| D35 | Sandbox image bumps via Renovate: image CI also pushes a moving tag (`main` since D36, was `custom`); this repo pins `t3-agent:main@<digest>`; Renovate opens a digest PR when it moves (no release-age wait, no automerge, because merging restarts sandboxes). `scripts/bump-image.sh` stays as manual fallback. Chosen over Argo CD Image Updater: no extra controller, no write access to this repo from the cluster | 2026-12-07 |
| D36 | Fork dropped (upstream moves too fast to maintain one). New repo `cicdamen-infra/t3-agent` (not a fork): Dockerfile installs upstream's released Linux runtime `t3-<ver>-linux-x64.tar.gz`, checked against the release's `SHA256SUMS`; CI pushes `<t3 ver>-<sha12>` and moves `:main`. Renovate there bumps T3 (1-day wait) and tools (3 days). Released versions also match the released phone/Mac apps. Lost: fork patch D34 (startup pairing token back in pod logs; expires 5 min after start) and the fork's own feature work (dropped by choice). Same GHCR package; fork archived | 2026-12-07 |
| D33 | agent-sandbox stays vendored. Upgrades: Renovate notifies on the Dependency Dashboard (approval-only, no PR) → `scripts/update-agent-sandbox.sh <ver>` → review diff → commit. CRDs annotated `Prune=false,Delete=false` so Argo never deletes them (that would delete all Sandboxes). Upgraded v1.0.12 → v1.0.13 2026-12-06 (controller image only) | 2026-12-06 |
| D37 | *(Workflows revised by D43)* GitHub access via a GitHub App instead of the PAT (D28), for short-lived tokens without giving up "every repo, also new ones". App on CICDamen, installed on **all repositories**; permissions Contents/Pull requests/Issues RW, Actions/Commit statuses/Checks R, **no Workflows** (an agent can't edit `.github/workflows` or use CI to read Actions secrets), no Administration/Secrets. CronJob `github-token` in `agents-ops` mints an installation token (valid 1 h) every 20 min into Secret `agents/github-token`; sandboxes mount it as a file (kubelet refreshes it in place) and a `gh` wrapper on PATH exports it, so git keeps working through D29. The App key (Secret `agents-ops/github-app`) never enters a sandbox: a stolen token is useless within the hour. Pushes and PRs appear as `<app>[bot]`, so the agent's PRs can be approved by Casper. Minter Role: get/update on that one Secret, plus `create` (RBAC can't limit create by name) | done 2026-12-08 |
| D38 | Login shells keep the GitHub wrapper: Debian's `/etc/profile` overwrites `PATH`, and agents (Claude Code, Codex) run commands in login shells, so they got the bare `/usr/local/bin/gh` without the D37 token and could neither push nor open PRs (a `kubectl exec` shell worked). The pod's PATH lives in `SANDBOX_PATH` (`PATH=$(SANDBOX_PATH)`); `/etc/profile.d/github-path.sh` (ConfigMap `sandbox-profile`, `subPath` mount) restores it in login shells; git's credential helper calls `/opt/github/bin/gh` by absolute path | 2026-12-09 |
| D39 | Agents may propose changes to `homelab-k3s`, the operator merges. Repo made public (history rewritten first: personal data, `hermes/` and the padel-booker request removed; that request and the booking login URL now live in Secrets), so Argo fetches over HTTPS without a deploy key and a ruleset can protect `main`: PRs only, 1 approval, no force push or deletion, org admins may bypass for PRs. `cicdamen-agent` installed on `cicdamen-infra` for **only** `homelab-k3s`; the minter adds `token-infra` narrowed at mint time to that repo with Contents/Pull requests write. The App cannot approve its own PR, so nothing reaches Argo without the operator. `t3-agent` stays out of reach (image CI) | 2026-12-09 |
| D40 | Disk cleanup is a Claude Code skill, not a tool in the image. `sandbox-cleanup` (ConfigMap, directory mount at `~/.claude/skills/sandbox-cleanup`) runs `cleanup.sh`: a report against the `/tmp` (4 GiB) and `/cache` (10 GiB) emptyDir limits, whose overrun evicts the pod, and a scan of finished Claude Code session temp dirs, dead git writes (`tmp_pack_*` etc.) and caches. It lists only paths untouched for 24 h that no process holds (`/proc` fd, cwd, maps; works under gVisor), and `delete` re-scans and removes only listed paths the user approved. Considered: walle (Swift tool for Claude/Codex exhaust). Its Linux port works under gVisor after a `/proc` read fix, but a 77 MB binary plus a Swift build stage in `t3-agent` is out of proportion: `/tmp` and `/cache` are emptied on every restart and the workspace held ~50 MB of agent exhaust. Revisit if the workspace volume fills | 2026-12-12 |
| D41 | `token-infra` is no longer narrowed to `homelab-k3s` at mint time; it covers the repos selected on the App's `cicdamen-infra` installation (*Only select repositories*: `homelab-k3s`, `homelab-dashboard`). Permissions stay narrowed in the minter (Contents/Pull requests write, Checks/Commit statuses read). Reason: a new infra repo for agents then needs only a GitHub setting, not a change here. Lost: the second gate (installation + minter) on which repos agents can write. Guards: never select `t3-agent` (D31) or *All repositories*; PR-only comes from a `main` ruleset (1 approval, no force push/deletion), so every selected repo needs one, preferably as an org ruleset on the default branch of all repos | 2026-12-12 |
| D42 | `token-infra` also gets **Issues write**. The engineering skills track work as GitHub issues in the infra repos (`homelab-dashboard` spec #3 and its tickets), and without it agents could create issues and labels but not edit an issue body, comment, or close one (`Resource not accessible by integration`). The App already holds Issues RW (D37), so this only widens the narrowing at mint time. Risk accepted: an agent can edit or close issues in the selected repos; issues don't reach Argo, and code still needs an approved PR | 2026-12-12 |
| D43 | The App gets **Workflows RW**, revising D37's "no Workflows": agents may write and change `.github/workflows` (CI for `homelab-dashboard`, image builds). Applies to both tokens: `token` (CICDamen, not narrowed at mint time) gets it as soon as the installation accepts the permission; `token-infra` asks for it in the minter. Risk accepted by the operator, who monitors the sandboxes: a workflow on a pushed PR branch runs before review, with that repo's Actions secrets, so an agent could read them; and an agent could weaken a repo's CI. Guards that remain: no Administration or Secrets permission (the App cannot read or set secret values directly or change rulesets), `main` rulesets with an approval, and short-lived tokens | 2026-12-12 |
| D44 | Agent commits and PRs carry no Claude attribution. T3 drives Claude Code through the Agent SDK with the `claude_code` system prompt, which adds a `Co-Authored-By` trailer unless settings turn it off. A Claude Code managed settings file (`attribution.commit` and `attribution.pr` empty) comes from ConfigMap `claude-managed-settings`, mounted read-only at `/etc/claude-code`. Chosen over `~/.claude/settings.json` on the PVC or `.claude/settings.json` per repo: managed settings load even when T3 skips user settings, cover every repo a sandbox touches, and an agent cannot edit them | 2026-12-16 |
| D45 | T3's clone and add-project pickers start in `/workspace/projects/`. They read T3 setting `addProjectBaseDirectory` and fall back to `~/` (HOME), whatever the container's `workingDir` is, so clones landed in `/workspace/home`. The t3 container's start command writes that setting into `$T3_BASE_DIR/userdata/settings.json` when it is empty, so a fresh volume gets it and a value chosen in the app (Settings → New projects) stays. T3's own "new project" flow is separate and creates repos under `$T3_BASE_DIR/projects` | 2026-12-24 |
| D46 | Naming: coding sandboxes are `coding-agent-<scope>` (pod, Sandbox, tailnet host) in namespace `coding-agents`, operator jobs in `coding-agents-ops`, Argo app `coding-agents` (`platform/coding-agents`). Assistant agents like steward are workloads with their own namespace, never in `coding-agents`: a namespace is the boundary for Secrets, quota and network policy, and they hold different credentials than sandboxes that run unreviewed code. The old setup (`agent-personal`, namespaces `agents`/`agents-ops`, app `agents`, `platform/agents`) is replaced by a fresh copy, not renamed: all work is pushed to remotes, so nothing is migrated, and no resource moves between Argo apps (which could prune a namespace and its hand-made Secrets). Both run side by side, each namespace with its own quota (memory limits overcommit the node meanwhile; requests fit), until the T3 clients are paired with `coding-agent-personal`; then the legacy app and folder are removed. The new sandbox joins the tailnet as `tag:coding-agent` (revises D12's `tag:agent`, same grants), so a future assistant with its own Tailscale node gets a tag of its own | 2026-12-26 |
| D47 | Nothing is mounted inside HOME. On a fresh workspace volume the runtime creates a mount point's parent directories as root, so the D40 skill mount at `~/.claude/skills/sandbox-cleanup` left `/workspace/home` root-owned and HOME unwritable for the agent (found on the fresh `coding-agent-personal`; `agent-personal` predates D40). The skill is mounted at `/opt/claude-skills/sandbox-cleanup` and the t3 startup command symlinks it into `~/.claude/skills`, so HOME is created by uid 1000. A volume already hit needs a one-time `sudo chown -R 1000:1000 <pv path>/home` on the host. Legacy `platform/agents` is left as is | 2026-12-27 |
| D48 | The t3 container sets no `workingDir`; its start command runs `mkdir -p /workspace/projects && cd /workspace/projects`. On a fresh workspace volume the runtime creates a missing `workingDir` as root before the command runs, so `/workspace/projects` was root-owned (755) and T3's clone failed with "Failed to create clone project" (found on the fresh `coding-agent-personal`). Same cause as D47; `fsGroup` does not apply to local-path volumes. A volume already hit is fixed by removing the empty folder (`rmdir /workspace/projects` as the agent, `/workspace` is 777) or `sudo chown 1000:1000 <pv path>/projects`, then restarting the sandbox | 2026-12-27 |
| D49 | The sandbox sets git's commit identity through `GIT_CONFIG_*` env vars in `sandbox.yaml`, next to the credential helper: `Casper Damen` <`46301167+CICDamen@users.noreply.github.com`>, GitHub's private noreply address (no real inbox in Git), so commits link to Casper's account. Found on the fresh `coding-agent-personal`: the old sandbox had a hand-made `~/.gitconfig` on its volume, the new one had none and `git commit` failed. Env config sits at command-line scope, so a repo-local `user.*` does not override it. PRs are still opened by `cicdamen-agent[bot]` | 2026-12-27 |
| D50 | The `gh` wrapper also presents the two App tokens as two `gh` accounts, `cicdamen-agent` (`token`) and `cicdamen-agent-infra` (`token-infra`), and the t3 start command seeds T3's account rule "owner `cicdamen-infra` → `cicdamen-agent-infra`" unless that owner has a rule. Why: T3's own GitHub calls (PR tool, PR status) do not use git's credential helper or `gh pr create`; T3 runs `gh auth token --hostname github.com [--user <account>]` from its own directory and picks the account by owner/repository rules in Settings → Source control. The wrapper's choice by argument, `GH_REPO` or origin never saw `cicdamen-infra` there, so T3 got the `CICDamen` token and GitHub answered "Resource not accessible by integration" (#46). The wrapper answers `gh auth status --json hosts` (tokenSource is the file path: T3 would treat `GH_TOKEN` as a server-wide override and ignore its rules), `gh config get user` (active account: `cicdamen-agent`) and `gh auth token --user`. Read from the T3 0.1.17 binary, not from docs; recheck after T3 upgrades. Account names must match T3's `^[A-Za-z0-9][A-Za-z0-9_-]{0,38}$`, so not the bot login `cicdamen-agent[bot]`. A rule removed in Settings comes back at the next start | 2026-12-27 |
| D14 | gVisor pinned to `release-20261123.2`, platform systrap (default), `systemd-cgroup=true` (kubelet uses systemd driver) | Phase 1 |

### Proposed repo layout (D9)
```
homelab-k3s/
  clusters/homelab/root.yaml     # root Application, bootstrapped once with kubectl apply
  apps/                          # one Argo Application per component
    gvisor.yaml
    agent-sandbox.yaml
    coding-agents.yaml
  platform/
    gvisor/                      # RuntimeClass
    agent-sandbox/               # kustomization → pinned release manifest
    coding-agents/               # namespace, quota, limitrange, netpol, Sandboxes; ops/ for operator jobs
  docs/                          # this file
```

## Deviations from / additions to the brief
1. **Tailnet lateral movement:** NetworkPolicy doesn't cover traffic inside the sidecar's own WireGuard
   tunnel. Tailscale ACLs (D12) are required, not optional.
2. **Tailscale sidecar state:** the default `tailscale/tailscale` image stores state in a k8s Secret
   (needs SA token) — conflicts with `automountServiceAccountToken: false`. Use `TS_KUBE_SECRET=""`
   + `TS_STATE_DIR` on a small PVC. Use a tagged, reusable, pre-approved auth key.
3. **Egress block list** (NetworkPolicy `except`): 10.42.0.0/16, 10.43.0.0/16, 192.168.2.0/24,
   172.17.0.0/16, 192.168.122.0/24, 100.64.0.0/10.
4. **Capacity:** ~1.5–2 GiB per sandbox → 2–3 concurrent sandboxes max; size ResourceQuota accordingly.
5. **Node 26** for the image (D13).

## Secrets to create manually
Namespace `coding-agents`:
- `claude-auth`: `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`)
- `tailscale-auth`: `TS_AUTHKEY` (tagged `tag:coding-agent`, reusable, pre-approved, D46)

Namespace `coding-agents-ops`:
- `github-app`: `client-id`, `installation-id`, `private-key.pem` of the sandbox GitHub App (D37). Setup below.

Not created by hand: `coding-agents/github-token` is written by the `github-token` CronJob.

### GitHub App setup (D37)
1. GitHub (as CICDamen) → Settings → Developer settings → GitHub Apps → New GitHub App. Name e.g. `cicdamen-agent`,
   homepage any URL, **Webhook off**, "Only on this account".
2. Repository permissions: Contents RW, Pull requests RW, Issues RW, Workflows RW (D43), Actions R, Commit statuses R,
   Checks R (Metadata R is automatic). Nothing else, in particular no Administration or Secrets.
3. Create, note the **Client ID**, generate a **private key** (.pem download).
4. Install App → CICDamen → **All repositories**. The installation ID is the number at the end of the URL of
   the installation's settings page (`.../settings/installations/<id>`).
5. On the host:
   ```sh
   kubectl -n coding-agents-ops create secret generic github-app \
     --from-literal=client-id=<client id> --from-literal=installation-id=<id> \
     --from-file=private-key.pem=<downloaded .pem>
   kubectl -n coding-agents-ops create job --from=cronjob/github-token github-token-now
   kubectl -n coding-agents-ops logs job/github-token-now   # "coding-agents/github-token updated, token expires ..."
   ```
   Then delete the .pem download.
6. Infra token (D39, D41): install the App on org `cicdamen-infra` with *Only select repositories* → `homelab-k3s`
   (later repos are added there; never `t3-agent`), then
   ```sh
   kubectl -n coding-agents-ops patch secret github-app --type merge -p '{"stringData":{"infra-installation-id":"<id>"}}'
   kubectl -n coding-agents-ops create job --from=cronjob/github-token github-token-now
   kubectl -n coding-agents-ops logs job/github-token-now   # "... token-infra: ok"
   ```
   Ruleset on `homelab-k3s` `main`: require a PR with 1 approval, block force pushes and deletions, bypass for
   Organization admin (pull requests only).

## Open questions
- App Store T3 Code app version (must speak protocol v2).
- Pinned versions to choose in Phase 1–3: gVisor release, agent-sandbox release, t3 commit, Claude Code version.

## Phase 1 notes
- gVisor now ships as `gvisor.tar.bz2` per release (no standalone `runsc` URL anymore):
  `https://storage.googleapis.com/gvisor/releases/release/<ver>/x86_64/gvisor.tar.bz2` (+ `.sha512`).
  Install `runsc`, `containerd-shim-runsc-v1` **and the `gvisor-bin/` directory** (sentry, gofers, helpers)
  into `/usr/local/bin` — runsc looks for `/usr/local/bin/gvisor-bin/gvisor_sentry` next to itself.
- k3s does **not** auto-detect runsc (its built-in RuntimeClass list has no gvisor).
- k3s v1.35 runs containerd 2.x → template file is `config-v3.toml.tmpl` (not `config.toml.tmpl`),
  starting with `{{ template "base" . }}` to extend the k3s default.
- Host install script (reproducible, pinned, checksummed): `hosts/homelab/install-gvisor.sh` (see `hosts/homelab/README.md`), then restart k3s.
- runsc options in `/etc/containerd/runsc.toml`. KVM platform is a possible later perf tweak.

## Phase 2 notes
- Vendored `platform/agent-sandbox/vendor/sandbox-with-extensions-v1.0.12.yaml` (sha256 in kustomization.yaml).
- Installs namespace `agent-sandbox-system`, CRDs Sandbox / SandboxTemplate / SandboxClaim / SandboxWarmPool,
  controller `registry.k8s.io/agent-sandbox/agent-sandbox-controller:v1.0.12` with `--extensions`.
- Controller RBAC is cluster-wide on pods/services/PVCs (expected; it's the controller, not the sandboxes).
- Argo app uses `ServerSideApply=true` (CRDs too large for client-side apply).

## Phase 3 notes (agent image)
- Fork branch `sandbox-image` (→ PR into `custom`): `sandbox/Dockerfile`, `.github/workflows/sandbox-image.yml`.
- Build: Node 26.13.1 trixie (digest-pinned), pnpm 12.14.0, filtered install (`t3...`, `@t3tools/web...`, root),
  `vp run --filter t3 build` → `apps/server/dist` (server bundle + web client), `pnpm deploy --prod` for native externals.
  Upstream's own CLI archive (`scripts/build-cli-archive.ts`) needs SEA + Rust resource-monitor + patchelf — not used.
- Runtime: node:26.13.1-trixie-slim, git, gh 2.106.1, ripgrep, fd, jq, build-essential, python3, uv 0.13.13,
  pnpm 12.14.0, Claude Code 2.1.337 (autoupdater disabled), tini. User `agent` uid 1000.
- Default CMD: `t3 serve --host 127.0.0.1 --port 3773 --base-dir /workspace/.t3 --no-browser` (T3 state on the PVC).
- CI tags: `custom-<sha12>` on push to custom; `<ref>-<sha12>` on manual dispatch (default ref main).
- GitHub Actions pinned by SHA: checkout v7.0.1, setup-buildx v4.4.1, login v4.8.0, build-push v7.4.0.
- Build gotchas: install filter must include `@t3tools/scripts...` (server build imports `typescript-legacy`);
  `pnpm deploy` needs `--legacy --config.allow-unused-patches=true` (mobile-only patches).
- Local test (fork main 6903ffa): image 2.66 GB, `t3 serve` → migrations OK, HTTP 200 on :3773.
- `t3 serve` printed a pairing QR (with token) to stdout on start → visible in pod logs. Fixed by D34; back since D36 (no fork).
- Fork default branch is `custom` → `workflow_dispatch` works from there.
- After merge: make GHCR package `t3-agent` public; dispatch with `ref=main` for the store-compatible image.

## Phase 4 notes
- Files: `apps/storage.yaml`, `platform/storage/` (StorageClass `local-path-retain`), `apps/agents.yaml`,
  `platform/agents/` (namespace w/ PSA `restricted`, ResourceQuota, LimitRange, NetworkPolicies,
  tailscale serve ConfigMap, `sandboxes/base`, `sandboxes/test`).
- Controller behaviour (v1.0.12 source): PVC name = `<claimTemplate>-<sandbox>` (e.g. `workspace-agent-test`),
  owned by the Sandbox → deleted with it; the Retain StorageClass keeps the PV/data.
- t3 binds 127.0.0.1 → probes are `exec curl`, not httpGet.
- Tailnet prerequisites (admin console): MagicDNS + HTTPS certificates enabled; `tag:agent` in tagOwners;
  grants: members → `autogroup:self` (all), members → `tag:agent` tcp:443, nothing from `tag:agent`.
  Auth key: reusable, pre-approved, tagged `tag:agent`, not ephemeral (state persists; only used on first login).

## Missing tools — how agents cope (security vs availability)
- User-space installs work: `uv`/`pip` in venvs, `npm`/`pnpm`, `uv tool install`, static binaries into `~/.local/bin`
  (persist on the PVC). `apt-get`/sudo do not (non-root, no caps) → agent reports or finds a user-space route.
- No Docker/containerd socket by design → no `docker compose` for Postgres/Redis. Options: embedded/user-space
  alternatives, extra sidecar containers in that project's overlay, or a hosted service over 443.
- Egress only 443 → git over SSH (22), DB ports, plain-HTTP (80) fail. Use HTTPS (git authenticates through gh, D37).
- gVisor: some syscalls unsupported, slower file-heavy work (npm install, builds). Most dev tooling works.
- Knobs if friction is too high: allow port 80; passwordless sudo inside gVisor (root is still sandboxed by gVisor);
  per-project derived image with extra apt packages.

### Isolation test 2026-12-05 (`tests/netcheck.yaml`, gVisor pod in `agents`)
DNS ok · api.anthropic.com:443 + github.com:443 reachable · blocked: k8s API (10.43.0.1:443, 192.168.2.50:6443),
LAN router :80/:443, host Tailscale IP, ArgoCD pod, Traefik on node, internet :80, github :22.
Re-run: `tests/netcheck.sh`

## Phase 5 notes
- Tailnet name: `<tailnet>.ts.net`. `agent-test` = 100.90.141.20, tagged `tag:agent`, LE cert via tailscale serve.
- Verified: homelab → https://agent-test.<tailnet>.ts.net HTTP 200; agent-test → homelab:22 / mac:22 blocked (ACL).
- agent-sandbox v1.0.12 does **not** roll a standalone Sandbox's pod when its podTemplate changes (only warm pools
  track template hashes). After any spec/image change: `scripts/restart-sandbox.sh <project>` (PVCs keep data).
  Automate later (Phase 6: e.g. Argo PostSync hook).
- `t3 pair` advertises the server's own origin (127.0.0.1); `--tailscale` needs a local tailscale CLI (sidecar has it,
  t3 container doesn't). `scripts/pair.sh` mints the token and builds the tailnet URL + QR (uvx qrcode).
- Tailscale sidecar state must be a subdir (`/var/lib/tailscale/state`): tailscaled chmods it, volume root is root-owned.
- Gotcha: pairing tokens are one-time. Scanning the QR with the iPhone **camera** opens the link in the browser,
  which consumes the token for a web session; the app then reports "The environment credential is invalid".
  Scan from inside the app (Add environment) or type host + code.
- Mac (Phase 7): Settings → (Connections) first page → **Environments** heading → small **+ Add environment** at the
  right of the heading (muted, easy to miss) → *Remote link*: host `agent-<project>.<tailnet>`, code from `pair.sh`.
- Client sessions last 30 days and are extended when the client connects (iPhone session issued 12-06 expires
  2027-01-06). A client unused for 30 days must be paired again.
- Switch to release builds (D36, 2026-12-07): the fork image ran unreleased upstream code, so the T3 database already
  had migrations 131–133 that 0.1.14 doesn't know. The server logs "migration history diverges" and skips them; it
  runs fine. It goes away with the first release that ships those migrations (0.1.15). Rollback if needed:
  `scripts/bump-image.sh custom-de6eb6e3c40e` (keep the old `custom-*` GHCR versions until 0.1.15 runs).
  Keybinding warnings come from newer entries in the same state; harmless.
- Debug pairing: `auth_pairing_links` / `auth_sessions` tables in `/workspace/.t3/userdata/statev2.sqlite`
  (read with `node -e` + `node:sqlite`, readOnly; skip token/hash columns).

### Finding 2026-12-05: netpol startup window
Running `tests/netcheck.sh` right after pod start: k8s API (service + node:6443) and LAN router :80 were REACHABLE
for the first seconds, then blocked. Re-run with a 15 s delay: everything blocked. Cause: kube-router programs
per-pod rules asynchronously after the pod starts. Mitigated by `netpol-gate` (D25); netcheck now measures the
time to enforcement before testing.

## Outstanding (as of 2026-12-09)

Cutover to `coding-agents` (D46):
- [x] ~~Tailnet policy: `tag:coding-agent` with the same grants as `tag:agent`; auth key tagged `tag:coding-agent`~~ — 2026-12-27, `coding-agent-personal` is online as `tag:coding-agent`.
- [x] ~~Secrets `claude-auth`, `tailscale-auth` in `coding-agents`, `github-app` in `coding-agents-ops`; first token Job~~ — 2026-12-27, `github-token` CronJob completes, sandbox 2/2 Running.
- [x] ~~Check isolation: `tests/netcheck.sh`~~ — 2026-12-27.
- [x] ~~Pair iPhone and Mac: `scripts/pair.sh personal <label>`; clone the repos again~~ — 2026-12-27.
- [x] ~~Remove `apps/agents.yaml` and `platform/agents`, plus the legacy lines in `scripts/` and `tests/`~~ — the `agents` Application has no cascade finalizer, so root prunes only the Application and leaves its resources running. After the merge: `kubectl delete ns agents agents-ops`.
- [x] ~~Delete the PVs that claimed `agents/workspace-agent-personal` and `agents/tailscale-agent-personal` (the Released ones from the original sandbox, which hold its old workspace, plus the empty pair Argo provisioned when it recreated the Sandbox on 2026-12-27), the `agent-personal` machine in Tailscale, and the old environment in the T3 apps~~ — 2026-12-27. Namespaces `agents`/`agents-ops` deleted; the old workspace was checked first (no uncommitted changes, unpushed commits, stashes or extra worktrees); the four PVs and their directories under `/var/lib/rancher/k3s/storage/` removed.
- [x] ~~Remove `tag:agent` from the tailnet policy and revoke the old `tag:agent` auth key (valid until 2027-03)~~ — 2026-12-27.

GitHub App rollout (D37):
- [x] ~~App `cicdamen-agent` + Secret `agents-ops/github-app`~~ — 2026-12-08 (installed on all repos, 36).
- [x] ~~Merge (#7) + first token Job~~ — 2026-12-08. The first run failed with `Permission denied` on the App key:
      Secret volume files are root-owned and the Job ran as uid 1000 without `fsGroup` (fixed in #8).
- [x] ~~Sandbox reads the token~~ — `/run/github/expires_at` present, `gh api /installation/repositories` sees 36
      repos, `git ls-remote` over HTTPS works.
- [x] ~~Token refreshed in place under gVisor~~ — the 10:20 UTC CronJob run moved `expires_at` from 11:00 to 11:20
      in the running pod, no restart. No refresh sidecar needed.
- [x] ~~Push + PR as the bot~~ — 2026-12-08, test PR CICDamen/recipe-generator#25 authored by `cicdamen-agent[bot]`,
      reviewable by Casper.
- [x] ~~Workflows refused~~ — push of `.github/workflows/d37-test.yml` rejected: "refusing to allow a GitHub App to
      create or update workflow … without `workflows` permission".
- [x] ~~Revoke the D28 PAT, delete Secret `agents/github-auth`~~ — 2026-12-08. Test PR #25 closed.

Agent PRs on homelab-k3s (D39):
- [x] ~~History rewrite, public repo, Argo over HTTPS, padel-booker request in Secrets~~ — 2026-12-09.
- [x] ~~`cicdamen-agent` on `cicdamen-infra`, only `homelab-k3s`~~ — 2026-12-09 (installation 190995593).
- [ ] Ruleset on `main`: required approvals 1 (was 0) and bypass for Organization admin (pull requests only).
- [ ] Add `homelab-k3s` to the Renovate installation (selected repos) after the repo was recreated.
- [ ] After merge: `infra-installation-id` in `github-app`, mint now, log shows `token-infra: ok`.
- [ ] From a sandbox: clone `cicdamen-infra/homelab-k3s`, push a branch, open a PR; merge must be refused without
      approval.
- [ ] Delete the unused SSH repository Secret for `homelab-k3s` in namespace `argocd`.

Login-shell PATH (D38):
- [ ] Merge, sandbox restarted by `roll-sandboxes`; check `bash -lc 'command -v gh; gh auth status'` shows
      `/opt/github/bin/gh` and `cicdamen-agent[bot]`, then an agent pushes and opens a PR from a T3 thread.
- [ ] Move `padel-booker` from `/workspace/home` to `/workspace/projects` (cloned into HOME before `workingDir`
      was set) and re-point its T3 project.

Infra repos chosen on the App (D41):
- [ ] Org ruleset on `cicdamen-infra`: default branch of all repos, PRs with 1 approval, no force push or deletion,
      bypass for Organization admin (pull requests only). Until then, a per-repo ruleset on `homelab-dashboard`.
- [ ] After merge and sync: mint now, then from a sandbox `gh api installation/repositories` (with an infra
      `GH_REPO`) lists `homelab-k3s` and `homelab-dashboard`, not `t3-agent`.
- [x] ~~Push the first `homelab-dashboard` commit (repo is empty, so `main` needs a first commit before PRs work)~~ — done; it now builds
      an image and is deployed from `workloads/homelab-dashboard`.

Sandbox cleanup skill (D40):
- [x] ~~Merge (#8); sandbox restarted, skill mounted and listed~~ — 2026-12-12. `SKILL.md` and `cleanup.sh` present
      (read-only, 0555 via `..data` symlinks), Claude Code lists `sandbox-cleanup` and invokes it by name.
- [x] ~~Run the skill~~ — 2026-12-12: `report` works (`/tmp` 1.4 MB of 4 GiB, `/cache` 13 MB of 10 GiB,
      `/workspace` 2.1 GB); `scan` found nothing, as the restart had just emptied `/tmp` and `/cache`. The
      approve → `delete` path was tested in the sandbox before the merge (held dir skipped, idle dir and
      `tmp_pack_*` deleted, a non-candidate path refused), not yet on real leftovers.

Small / manual:
- [x] ~~T3's built-in PR tool (`pull_request_create`) cannot open PRs on `cicdamen-infra` repos ("Resource not accessible by integration", #46): T3 asked `gh` for a token outside the repo and got the `CICDamen` one. Fixed by D50; after the merge check Settings → Source control lists both accounts with the `cicdamen-infra` rule, and open a test PR on `homelab-k3s` with T3's PR tool.~~ — 2026-12-27: draft #49 opened by T3's PR tool as `cicdamen-agent`, then closed and its branch deleted.
- [x] ~~`github-auth` Secret~~ — PAT per D28, clone/push verified 2026-12-06.
- [x] ~~Delete the Released PVs of `agent-test`~~ — gone (checked 2026-12-08).
- [x] ~~Remove the old system Claude Code~~ — gone (checked 2026-12-06).
- [ ] Optional: revoke the Chrome web session `iphone` in T3 connections (expires 2027-01-04 anyway).
- [ ] Tailscale auth key expires after 90 days — only needed when creating a *new* sandbox; regenerate then.
- [x] ~~Re-check upstream workflows after fork syncs (D18)~~ — no fork any more (D36).
- [x] ~~`custom` is behind `main`~~ — `custom` contains `main` (+12 commits), checked 2026-12-06.
- [x] ~~Fork `main` behind upstream~~ — synced 2026-12-06 (+205 commits); Renovate does not sync upstream, do it by hand.

After the org move (D31):
- [x] Image now `ghcr.io/cicdamen-infra/t3-agent@sha256:6f425c5d…` (`custom-57f96e29b7e8`: fork main synced with
      upstream 2026-12-06 (+205 commits, still orchestration-v2) + mise v2026.12.2). Pinned by digest from now on.
- [ ] A private repo in org `cicdamen-infra` needs deploy keys enabled (org setting) before Argo can fetch it over SSH. `homelab-k3s` is public and fetched over HTTPS without credentials.
- [ ] A new sandbox needs a *valid* `tailscale-auth` key even while existing sandboxes keep running on saved state
      (the old key was invalid on 2026-12-06; replaced).

Renovate (D30) — Mend app on org `cicdamen-infra` (interactive mode, PRs on, onboarding off); first PRs 2026-12-07:
- `t3-agent` repo `renovate.json`: T3 server (own PR, 1-day wait), tools grouped into one PR (3 days), node majors
  only on request. T3, gh and mise are checked against their release's checksum file, so Renovate only bumps versions.
- This repo `renovate.json`: tailscale (tag + digest), `t3-agent:main` digest (D35). Not covered, bump by hand:
  agent-sandbox (Renovate notifies only, D33), gVisor (`hosts/homelab/install-gvisor.sh`), `tests/netcheck.yaml` curl image.

Phase 6 candidates:
- [ ] `homelab-dashboard` has **no `main` ruleset** (found 2026-12-12), so `token-infra` can merge there without an
      approval, against the D41 guard; agent PRs #1 and #2 merged unreviewed (docs only). Operator: add the
      ruleset (PRs only, 1 approval, no force push/deletion), ideally as an org ruleset on every repo's default branch.
- [x] Auto-restart sandbox pods on Sandbox spec change — `platform/agents/ops` (D32).
- [x] Image bumps without manual edits — Renovate digest PRs on the moving `:main` tag (D35), no Image Updater needed.
- [x] ~~No startup pairing token in pod logs~~ — accepted risk (2026-12-08). Upstream 0.1.15 has no switch:
      `t3 serve` hides the token only when T3's own launcher starts it over IPC. Reading pod logs needs cluster
      access, which can run `t3 pair` anyway, and the token expires 5 min after start.
- Pairing without kubectl (token from a Secret / pairing endpoint) — not needed while one operator pairs via `pair.sh`.
- [x] `systemd-inhibit ENOENT` warnings (keep-awake; tool absent in container) — T3 server setting *Background activity →
      Keep awake while agents work* = off (stored on the PVC; redo per new sandbox).
- [x] mise "run mise self-update" hint — `MISE_DISABLE_UPDATE_WARNING=1` in the sandbox env (mise is pinned in the image).
- ~~Image size (2.66 GB)~~ — dropped (2026-12-08): not worth the effort for one node with the image cached.
- [x] ~~Claude Code version bumps~~ — Renovate in `t3-agent` tracks `@anthropic-ai/claude-code` (autoupdater stays off in the image).
- FQDN egress allowlist (needs Cilium) — see *Later, optional* below.

Later, optional:
- [ ] Delete the old `custom-*` tags of `ghcr.io/cicdamen-infra/t3-agent`.
  - Trigger: the Renovate PR that moves `t3-agent:main` to T3 0.1.15 is merged and the sandboxes run on it.
  - 0.1.15 matches the database again (migrations 131–133), so a fork image is no fallback any more. Delete after
    one or two days of normal use.
  - Timing: 0.1.15 was released 2026-12-08; Renovate waits one day before opening the PR.
- [ ] FQDN egress allowlist (which websites sandboxes may reach).
  - Needs a different network plugin (Cilium) in place of kube-router: the biggest risk to the whole cluster.
  - Only after explicit agreement: a written plan first, then a maintenance window where downtime is fine.
  - Not urgent: sandboxes already reach only port 443, no local network and no cluster API (`tests/netcheck.sh`).
