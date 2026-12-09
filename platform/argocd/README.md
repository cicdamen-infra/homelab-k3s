# platform/argocd — Argo CD

Argo CD itself, managed by Argo CD (`apps/argocd.yaml`), so upgrades and UI exposure are commits.
The UI is at `https://argocd.casperdamen.eu`, reachable from the tailnet only (see [the root README](../../README.md#how-you-reach-the-cluster)).

| File | What |
|---|---|
| `vendor/install-<version>.yaml` | The official upstream install manifest, copied unchanged (source URL and sha256 in `kustomization.yaml`). |
| `kustomization.yaml` | Patches on top of the vendored manifest (below). |
| `ingress.yaml` | Ingress for `argocd.casperdamen.eu` on Traefik's `websecure` entrypoint, Let's Encrypt certificate. |
| `middleware.yaml` | `tailscale-only` Traefik Middleware: rejects any source outside `100.64.0.0/10`. |

**Patches:**
- `server.insecure: "true"`: Traefik terminates TLS, so `argocd-server` serves plain HTTP behind it.
- No anonymous access and no default role: only the admin login gets in.
- CRDs are `Prune=false,Delete=false`: deleting the Application CRD deletes every Application, `root` included.
- `argocd-secret` and `argocd-notifications-secret` are removed from the manifest. They hold the admin password and
  session signing key, are created by hand and stay out of Git and Argo.

**Bootstrap:** `clusters/homelab/root.yaml` is the one Application applied by hand. Pruning is off for this app, so a
bad commit cannot delete Argo's own components.

**Upgrade:** download the new release's `install.yaml` into `vendor/`, update the path and sha256 in
`kustomization.yaml`, review the diff, commit. Never edit `vendor/` by hand.

**Recovery:** a broken sync here can take down the UI. Re-apply a known-good commit with
`kubectl apply --server-side -k platform/argocd`.
