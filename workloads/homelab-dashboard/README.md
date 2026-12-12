# homelab-dashboard

Read-only status page for the homelab at `https://dashboard.casperdamen.eu`: the Machine's usage now, with history.
Source and image: [cicdamen-infra/homelab-dashboard](https://github.com/cicdamen-infra/homelab-dashboard)
(CI pushes `ghcr.io/cicdamen-infra/homelab-dashboard:main`, a public package; Renovate bumps the digest here).

- `dashboard` Deployment + Service: one pod running the collector (a reading every 10 s) and the web server on
  8080. `replicas: 1`, `Recreate`: SQLite on an RWO volume, never two writers. `GET /health` is both probes; it is
  503 until the first collector round and when the collector stalls, so a stalled collector restarts the pod.
- Host access (homelab-dashboard ADR-0002): runs as root under the default runtime (not gVisor), with host `/proc`
  and `/sys` mounted read-only at `/host/proc` and `/host/sys` (`HD_HOST_ROOT=/host`). Root is only for RAPL's
  root-only energy counter; every capability is dropped and the root filesystem is read-only. That is why the
  namespace enforces the `privileged` Pod Security level instead of `restricted`.
  Later Sources add `/dev/sda` with `CAP_SYS_RAWIO`, the host `/`, libvirt's read-only socket and a read-only
  ClusterRole; none are mounted or granted until the code that reads them lands.
- `dashboard-data` PVC (`local-path-retain`): SQLite history, 24 h of raw readings and 7 days of 1-minute averages.
  No backup: losing it costs the charts' history, nothing else.
- `ingress.yaml`: tailnet only (Traefik on the Tailscale IP plus the `tailscale-only` middleware). No login.
- `networkpolicy.yaml`: in, only from the host (Traefik and the kubelet's probes, both `10.42.0.1`); out, only the
  Kubernetes API (`192.168.2.50:6443`, and the `10.43.0.1:443` Service). No DNS.

No Secrets.

DNS (by hand): A record `dashboard.casperdamen.eu` → `100.80.102.19` at TransIP.

## Operating

```bash
kubectl -n homelab-dashboard logs deploy/dashboard          # startup line: listen address, host root, database
kubectl -n homelab-dashboard get pod -l app.kubernetes.io/name=dashboard   # Ready once /health answers 200
```

The image has no shell, so `kubectl exec` is no use; check the database through the page or by reading the PVC's
folder on the node.
