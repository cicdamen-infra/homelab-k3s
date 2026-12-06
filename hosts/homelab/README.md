# Host: homelab

Setup that lives on the node itself rather than in Kubernetes. These steps need `sudo`.
They are kept in this repo so the node can be rebuilt the same way: every version is pinned and checksummed.

Machine: bare-metal Intel N97 (4 cores, 11 GiB), Ubuntu 24.04, k3s v1.35.4+k3s1 (containerd 2.x).
LAN 192.168.2.50, Tailscale 100.80.102.19.

## gVisor runtime

**Why:** agent sandboxes run code we did not write (dependencies, agent-generated scripts). A normal container shares
the host kernel, so a kernel bug can be an escape. gVisor puts a user-space kernel between the container and the host:
the sandbox's system calls hit gVisor, not Linux. Kubernetes cannot install a container runtime by itself, so this
part is a host script; the cluster side (the `gvisor` RuntimeClass that pods select) is in `platform/gvisor/`.

```sh
sudo bash hosts/homelab/install-gvisor.sh   # pinned release, sha512-checked, does not restart k3s
sudo systemctl restart k3s                   # ask first: briefly interrupts the API
```

What the script does:
- Installs `runsc`, `containerd-shim-runsc-v1` and the `gvisor-bin/` helper folder into `/usr/local/bin`.
  runsc looks for `gvisor-bin/gvisor_sentry` next to itself.
- Writes `/etc/containerd/runsc.toml` with `systemd-cgroup = "true"`, because the kubelet uses the systemd cgroup driver.
- Writes `/var/lib/rancher/k3s/agent/etc/containerd/config-v3.toml.tmpl`. It starts with
  `{{ template "base" . }}` and adds the `runsc` runtime. On k3s with containerd 2.x the file is
  `config-v3.toml.tmpl`, not `config.toml.tmpl`.

Check: `sudo grep -A6 runtimes.runsc /var/lib/rancher/k3s/agent/etc/containerd/config.toml`.
The `gvisor` RuntimeClass itself is managed by Argo in `platform/gvisor/`.

To upgrade, update `GVISOR_VERSION` and `SHA512` in the script, re-run it, and restart k3s.
