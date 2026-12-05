# Handoff: Isolated agent sandboxes on k3s, controlled from phone (T3 Code)

## Goal
Run coding-agent sessions (Claude Code) in isolated sandboxes on this homelab's k3s cluster. Control them from my iPhone, and later from my Mac, using T3 Code (I plan to maintain a fork). Everything platform-level is managed through ArgoCD.

## Current state (known)
- Single homelab server running k3s and ArgoCD.
- My shell is zsh (oh-my-zsh). Node 22 is installed via nvm for user `homelab`. Claude Code is installed globally through nvm, not sudo.
- An older Claude Code copy may still exist under `/usr/local/lib/node_modules` from system Node 18. It can be removed with `sudo npm uninstall -g @anthropic-ai/claude-code`.
- I access the server via SSH from my phone.

## Architecture decisions (already made)
1. **Isolation runtime: gVisor (`runsc`) through a `RuntimeClass` named `gvisor`.** It needs no KVM. Kata Containers is a possible later upgrade if KVM is available.
2. **Sandbox lifecycle: `kubernetes-sigs/agent-sandbox`** (Sandbox, SandboxTemplate, SandboxClaim, SandboxWarmPool CRDs). It's v1.x now. Pin a specific release.
3. **Granularity: one long-lived sandbox per project, not per task.** Each sandbox runs `t3 serve` plus Claude Code, with a PVC holding the repo. Per-task separation happens inside the sandbox through T3's worktrees and threads. This avoids re-pairing the phone for every session.
4. **Remote access: Tailscale.** Each sandbox gets a tailnet hostname, through a Tailscale sidecar in userspace-networking mode (safer under gVisor) or the Tailscale k8s operator. Never expose T3 to the public internet.
5. **GitOps boundary:** Argo manages the platform: RuntimeClass, agent-sandbox controller, namespace, policies, SandboxTemplate, and the long-lived per-project Sandboxes. Ephemeral SandboxClaims, if used later, are created at runtime and kept out of Git so Argo doesn't prune them.
6. **Claude auth:** a long-lived token from `claude setup-token`, stored as a k8s Secret and injected as `CLAUDE_CODE_OAUTH_TOKEN`. No interactive login per pod.
7. **T3 Code comes from my fork: https://github.com/CICDamen/t3code** (fork of `pingdotgg/t3code`). This is the repo we're actively working with. I develop on a custom branch, but **phase 1–5 start from the fork's `main`**: it tracks upstream, so it stays protocol-compatible with the App Store T3 Code app and lets us prove the infra first. After that we switch the sandbox image to builds of my custom branch. The fork may already be cloned on this machine, so look for it and find the custom branch name.

## Phased plan

### Phase 0: Discovery (read-only, report back before changing anything)
- k3s version, node count, CNI (flannel by default) and network policy support (k3s embeds a kube-router netpol controller).
- Whether KVM is available (`ls /dev/kvm`) and whether the host is itself a VM.
- ArgoCD setup: where the GitOps repo is, its structure (app-of-apps? kustomize/helm?), and how new apps get added.
- Container registry: is there a local one, or should images go to GHCR?
- Whether Tailscale is already installed on the host or cluster.
- Default storage class (local-path?) for PVCs.
- My T3 Code fork (https://github.com/CICDamen/t3code): find the local clone, the custom branch and how far it diverges from `main`, how it currently builds and runs the server (`t3 serve` equivalent, port, bun/node version), and which protocol version it speaks compared with the current T3 mobile app.

### Phase 1: gVisor runtime
- Install `runsc` and `containerd-shim-runsc-v1` on the node.
- Check whether this k3s version auto-detects runsc. If it doesn't, register it in `/var/lib/rancher/k3s/agent/etc/containerd/config.toml.tmpl`, extending the k3s default template rather than replacing it.
- **Ask me before restarting k3s.**
- Add `RuntimeClass` `gvisor` (handler `runsc`) via Argo.
- Smoke test: run a pod with `runtimeClassName: gvisor` and confirm `dmesg` shows gVisor.

### Phase 2: agent-sandbox controller
- Add an Argo Application for agent-sandbox, using `sandbox-with-extensions.yaml` from a **pinned** release, through a kustomization with a remote resource or a vendored manifest.
- Verify the CRDs and the controller are healthy.

### Phase 3: Agent image
Dockerfile containing:
- Node 22, git, gh, ripgrep, and common build tools
- Claude Code (`@anthropic-ai/claude-code`)
- T3 Code server **built from my fork** (multi-stage build: build stage from the fork repo, runtime stage with only what's needed). Start with `main`, later the custom branch. Pin the deployed image to a commit-SHA tag, not a moving branch. It must stay protocol-compatible with the T3 mobile app I use; V2 servers reject V1 clients.
- A non-root user with a writable home directory
- Tailscale binaries if using the sidecar approach in the same image. A separate `tailscale/tailscale` sidecar is preferred.

Build the image and push it to the registry found in Phase 0. Preferably the Dockerfile lives in the fork repo, with CI (e.g. a GitHub Actions workflow pushing to GHCR) building on pushes to the custom branch. The GitOps repo then references image tags. Propose this before setting it up.

### Phase 4: Namespace, policies, template
- Namespace `agents`, with ResourceQuota and LimitRange.
- NetworkPolicy:
  - Default-deny ingress.
  - Egress allows DNS and TCP 443 (plus UDP 41641/3478 for Tailscale).
  - Egress **blocks the cluster CIDRs and my home LAN CIDR** to prevent lateral movement.
  - FQDN allowlisting (api.anthropic.com, github.com, registry.npmjs.org) would need Cilium. That's a later improvement, not now.
- `SandboxTemplate` `claude-t3`:
  - `runtimeClassName: gvisor`
  - `automountServiceAccountToken: false`, runAsNonRoot, drop ALL capabilities, seccomp RuntimeDefault
  - PVC for `/workspace`, emptyDir for caches
  - Env from Secret: `CLAUDE_CODE_OAUTH_TOKEN`, `GH_TOKEN` (scoped, fine-grained)
  - Main container runs `t3 serve` bound to localhost or the pod IP
  - Tailscale sidecar (userspace mode, `TS_AUTHKEY` from Secret, hostname `agent-<project>`), using `tailscale serve` to proxy to the T3 port
- One `Sandbox` per project, declared in Git, starting with a test project.

### Phase 5: Connect the phone
- `kubectl exec` into the sandbox, run `t3 pair`, and show me the QR code or pairing link so I can scan it in the T3 Code iOS app over the tailnet.
- Verify end to end: from the phone, start a thread, have Claude Code edit a file in the repo, and see the diff.

### Phase 6 (later): T3 fork automation
- Add fork features to automate pairing and registration (e.g. a pairing token from a Secret, or a small controller that creates a sandbox and returns a pairing link).
- Keep the server protocol-compatible with the store app, or plan to build the mobile app from the fork too.

### Phase 7 (later): Mac
- Add the same tailnet environments in the T3 Code desktop app.

## Release flow for fork changes
- **Server-only changes (the common case):** push to the branch → CI builds the image tagged `<branch>-<sha>` → bump the tag in the GitOps repo (manually, or later with Argo CD Image Updater) → Argo rolls the sandbox pod. The workspace PVC survives. The phone needs nothing new as long as the protocol is unchanged; the App Store app keeps working.
- **Changes in the mobile app (`apps/mobile`, Expo/React Native):** the App Store app won't have them, so I build my own iOS app from the fork, with its own bundle ID so it can sit next to the store app. Options:
  - Xcode + free Apple ID: sideload to the iPhone, but the install expires every 7 days.
  - Paid Apple Developer account: EAS Build or Xcode → TestFlight. Most convenient long term.
  - JS-only changes after that can go out as OTA updates (EAS Update / expo-updates) without reinstalling.
- If my server changes break protocol compatibility, I must use my own app build. Keep a `main`-based sandbox around as a fallback that works with the store app.
- Not part of phase 1–5. Only set this up when I actually change the mobile app.

## Constraints and guardrails
- Pin every version (agent-sandbox, t3, Claude Code base, gVisor). Both agent-sandbox and T3 Code move fast, and T3 calls itself very early.
- Platform changes go through Git/Argo, not `kubectl apply` drift. Ad-hoc kubectl is fine for debugging and for pairing.
- Ask before: restarting k3s, changing the CNI, touching host networking or firewall, or deleting anything.
- No secrets in Git. Use Sealed Secrets/SOPS if already present, otherwise create Secrets manually and tell me which ones.
- Sandboxes must never get cluster credentials, the host Docker/containerd socket, or hostPath mounts.

## Fallback
If the T3 fork is blocked, Claude Code's built-in Remote Control with the Claude mobile app works as a temporary control path, running inside the same sandboxes. The fork remains the intended path.

## Definition of done (phase 1–5)
From my phone, over Tailscale, I can open the T3 Code app, see the `agent-<project>` environment, start a Claude Code thread, and watch it work on a repo inside a gVisor-isolated pod that cannot reach my LAN or the k8s API. All of it is reproducible from the GitOps repo.
