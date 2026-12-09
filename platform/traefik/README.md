# platform/traefik — ingress (tailnet only)

A `HelmChartConfig` layered on k3s's bundled Traefik chart. k3s installs the chart itself
(`/var/lib/rancher/k3s/server/manifests/traefik.yaml`); this repo only sets its values.

**What it configures:**
- Host network. `web`/`websecure` (80/443) listen only on the homelab's Tailscale IP `100.80.102.19`; `ping` and
  `metrics` only on `127.0.0.1`. Nothing listens on the LAN or public addresses, and the Service is ClusterIP, so
  nothing else forwards 80/443 to Traefik. A LAN device without Tailscale gets "connection refused".
- Traefik sees each client's real source IP, so IP allowlists such as `tailscale-only` (`platform/argocd`) work as a
  second layer.
- HTTP redirects to HTTPS. Ingress status reports the Tailscale IP, so Argo CD shows Ingresses as Healthy.
- Let's Encrypt via DNS-01 against TransIP (resolver `letsencrypt`): no inbound internet access needed, also not for
  renewal.
- Runs as root with every capability dropped except `NET_BIND_SERVICE` (binding 80/443 on the host).

**Host-side state (not in Git):**
- TransIP API private key: `/etc/traefik/transip-private-key` on the host, created by hand, mounted via hostPath.
- ACME account and certificates: `/data/acme.json` on the traefik PVC. It must be root-owned; a restored or copied
  `acme.json` needs `chown 0:0` on the host first.

**Applying a change:** Argo syncs the `HelmChartConfig`, then k3s's helm controller reinstalls the chart. If no new
`helm-install-traefik` job runs, delete the old one: `kubectl -n kube-system delete job helm-install-traefik`.

**After a reboot** Traefik restarts until tailscaled has brought up `100.80.102.19`. That is expected.

**Exposing a new service:** an Ingress with `ingressClassName: traefik`, entrypoint `websecure`, cert resolver
`letsencrypt`, the `tailscale-only` middleware, and a TransIP A record pointing the name at `100.80.102.19`.
`platform/argocd/ingress.yaml` is the example.
