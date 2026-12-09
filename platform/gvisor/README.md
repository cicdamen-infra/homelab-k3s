# platform/gvisor — gVisor RuntimeClass

The `gvisor` RuntimeClass (handler `runsc`). Pods opt in with `runtimeClassName: gvisor`; the agent sandboxes and
the `tests/netcheck` pod do.

**Why:** sandboxes run code nobody reviewed (dependencies, agent-generated scripts). gVisor puts a user-space kernel
between the container and the host, so a Linux kernel bug is not directly an escape.

The runtime itself (`runsc`, `containerd-shim-runsc-v1`, the containerd config template) is installed on the node by
a host script, because Kubernetes cannot install a container runtime. See [hosts/homelab](../../hosts/homelab/README.md).
A pod with this RuntimeClass on a node without `runsc` fails to start.
