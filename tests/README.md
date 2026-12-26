# tests — isolation checks

`netcheck.sh` starts `netcheck.yaml`, a throwaway gVisor pod in `coding-agents` (or the namespace given as argument) under the same NetworkPolicies as the
sandboxes, prints what it could and could not reach, and deletes the pod.

```sh
tests/netcheck.sh
```

Expected: DNS works, the internet on port 443 is reachable, everything else (Kubernetes API, pods, services, LAN,
host, other internet ports) is blocked. Re-run after any change to network policies, the CNI or the host network.
