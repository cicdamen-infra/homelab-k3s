# homelab-dashboard

Read-only status page for the homelab at `https://dashboard.casperdamen.eu`: the host's usage and every App (Argo CD
Application) with its Status, CPU and memory, with history.
Source and image: [cicdamen-infra/homelab-dashboard](https://github.com/cicdamen-infra/homelab-dashboard)
(CI pushes `ghcr.io/cicdamen-infra/homelab-dashboard:main`, a public package; Renovate bumps the digest here).

- `dashboard` Deployment + Service: one pod running the collector (a reading every 10 s) and the web server on
  8080. `replicas: 1`, `Recreate`: SQLite on an RWO volume, never two writers. `GET /health` is both probes; it is
  503 until the first collector round and when the collector stalls, so a stalled collector restarts the pod.
- Host access ([ADR-0002](https://github.com/cicdamen-infra/homelab-dashboard/blob/main/docs/adr/0002-collector-host-access.md)): runs as root under the default runtime (not gVisor), with host `/proc`
  and `/sys` mounted read-only at `/host/proc` and `/host/sys` (`HD_HOST_ROOT=/host`). Root is only for RAPL's
  root-only energy counter; every capability is dropped and the root filesystem is read-only. That is why the
  namespace enforces the `privileged` Pod Security level instead of `restricted`.
  Both mounts are `recursiveReadOnly`, so the filesystems mounted under host `/sys` (cgroups, bpf, tracing) are
  read-only too. SMART data (Drive Health, the SSD's Temperature) comes from a file a host timer writes
  (`hosts/homelab/install-smart-export.sh`, see `hosts/homelab/README.md`): its folder
  `/var/lib/homelab-dashboard/smart` is mounted read-only at `/host/smart`, where the dashboard reads
  `smartctl.json` by default (`HD_SMART_FILE`). So the Pod gets no device and no capability (homelab-dashboard
  ADR-0003). Until the host step has run, Drive Health shows "unavailable".
- `rbac.yaml`: ServiceAccount `dashboard`, its token mounted only in the dashboard pod, bound to the read-only
  ClusterRole `homelab-dashboard-reader`: get, list and watch on Pods, PVCs, PVs, Nodes, `metrics.k8s.io` pods and
  nodes, `argoproj.io` Applications, and the owner-chain links between a Pod and its App (`apps` ReplicaSets,
  `batch` Jobs, `agents.x-k8s.io` Sandboxes). No write verb, no Secrets, no `nodes/proxy`.
- Storage mounts, read-only and `recursiveReadOnly` like `/proc` and `/sys`: host `/boot` (with `/boot/efi` inside),
  `/var/lib/rancher/k3s/agent/containerd`, `/var/lib/rancher/k3s/storage` and `/var/log`, each at its own path under
  `/host`. Not the host's whole `/`: its `/run` holds containerd's socket, which a read-only mount doesn't stop root
  from using (ADR-0002, which also says why this beats granting `nodes/proxy`). statfs of `/host`, the container's
  own overlay root, answers for the host's `/`. No mount propagation (`recursiveReadOnly` doesn't allow it): if
  `/boot` or `/boot/efi` is ever remounted, restart the pod.
- libvirt ([ADR-0002](https://github.com/cicdamen-infra/homelab-dashboard/blob/main/docs/adr/0002-collector-host-access.md)): host
  `/var/run/libvirt/libvirt-sock-ro`, the read-only socket and only that file, is mounted at the same path
  (`HD_LIBVIRT_SOCKET`); the dashboard runs `virsh --readonly domstats` against it every round to list VMs. The
  pod fails to start if the socket is missing (`type: Socket`). If libvirt recreates it, the VMs section shows
  "unavailable" until the pod restarts: `kubectl -n homelab-dashboard rollout restart deploy/dashboard`.
- `dashboard-data` PVC (`local-path-retain`): SQLite history, 24 h of raw readings and 7 days of 1-minute averages.
  No backup: losing it costs the charts' history, nothing else.
- `ingress.yaml`: tailnet only (Traefik on the Tailscale IP plus the `tailscale-only` middleware). The dashboard asks for a
  username and password on every page but `/health` (HTTP Basic auth, below); TLS keeps them off the wire.
- `networkpolicy.yaml`: in, only from the host (Traefik and the kubelet's probes, both `10.42.0.1`); out, only the
  Kubernetes API (`192.168.2.50:6443`, and the `10.43.0.1:443` Service). No DNS.

Secrets, created by hand (never in Git):

- `dashboard-login`: the username and password for the page, as `HD_USERNAME` and `HD_PASSWORD`
  ([ADR-0005](https://github.com/cicdamen-infra/homelab-dashboard/blob/main/docs/adr/0005-basic-auth-login.md)).
  Neither may be empty and the username can't contain `:`, or the dashboard won't start. Create it before Argo syncs
  the Deployment, which needs it to start:

  ```bash
  read -r -p 'Username: ' HD_USER; read -r -s -p 'Password: ' HD_PASS; echo
  kubectl -n homelab-dashboard create secret generic dashboard-login \
    --from-literal=HD_USERNAME="$HD_USER" --from-literal=HD_PASSWORD="$HD_PASS"
  unset HD_USER HD_PASS
  ```

  To change them: delete and recreate the Secret, then `kubectl -n homelab-dashboard rollout restart deploy/dashboard`
  (env is read at start).

DNS (by hand): A record `dashboard.casperdamen.eu` → `100.80.102.19` at TransIP.

## Operating

```bash
kubectl -n homelab-dashboard logs deploy/dashboard          # startup line: listen address, host root, database
kubectl -n homelab-dashboard get pod -l app.kubernetes.io/name=dashboard   # Ready once /health answers 200
```

The image has no shell, so `kubectl exec` is no use; check the database through the page or by reading the PVC's
folder on the node.
