# platform/storage — StorageClasses

`local-path-retain`: the same `rancher.io/local-path` provisioner as k3s's default `local-path`, with
`reclaimPolicy: Retain` and `WaitForFirstConsumer`.

**Why:** sandbox workspaces hold uncommitted work. If a Sandbox is removed from Git and Argo prunes it, its PVCs go
too; with `Retain` the PV and its data stay on the node until removed by hand.

**Cleanup:** released PVs are not deleted automatically. List them with `kubectl get pv | grep Released`, check
what is on them, then delete the PV and its directory on the node by hand.
