# blood-k8s

A small Kubernetes for your Mac: the control plane and the node in one
microVM, written in [Blood](https://github.com/anomalyco/blood). The goal is
the lightest Kubernetes distribution there is.

```sh
blood-k8s create              # a cluster named dev; kubectl now points at it
kubectl get nodes
blood-k8s stop                # and `start`; what runs in it comes back
blood-k8s delete
```

`blood-k8s help` lists the options. `--publish 8080:30080` makes a NodePort
reachable at 127.0.0.1:8080.

You get Kubernetes v1.36.6 with containerd, CoreDNS, Services and
NetworkPolicies. There is one node, no load balancer, no storage class and
no metrics server.

## Build

It needs macOS 15 or later on Apple Silicon, and:

- Blood 0.0.25 (in `~/.blood/bin`)
- `brew install llvm lld`, to link the guest's program for Linux
- [Bend](https://bend-lang.com) 2.0.40 and a checkout of
  [bend-vmm](https://github.com/chenhunghan/bend-vmm) in `~/bend-vmm` (or
  `$BEND_VMM`) that has commit `fa4a6eb`

```sh
scripts/build.sh              # makes out/blood-k8s and the two programs beside it
scripts/test.sh               # every check, then a real cluster; about a minute
```

`out/blood-k8s` finds `bend-vmm` and `blood-k8s-init` in its own directory:
keep the three together, and link to it from your `PATH`.

The first `create` downloads the guest's kernel and disks (about 75 MB) from a
[bend-vk8s](https://github.com/chenhunghan/bend-vk8s) release and checks each
against a SHA-256 in `app/assets.blood`.

## How it works

| Part | What it does |
|---|---|
| `plan/` | Every decision, without side effects: the boot as a list of steps, each daemon's flags, the manifests, when to give memory back |
| `guest/` | PID 1 in the VM: carries out the plan, restarts daemons, shuts down in order |
| `app/` | The `blood-k8s` command: downloads, the VM's life, your kubeconfig |

[bend-vmm](https://github.com/chenhunghan/bend-vmm) runs the VM on
Hypervisor.framework and gives it a network without root.

What keeps it small:

- The control plane runs as plain processes. CoreDNS is the only pod, and it
  runs a binary the node already has, so a new cluster pulls no image.
- SQLite (through kine) in place of etcd; the scheduler and the controller
  manager share a process; one binary holds all of Kubernetes.
- One node needs no overlay network, leader election or bootstrap tokens.
- Memory the guest frees goes back to macOS. While the node is idle, PID 1
  also shrinks the page cache. Freed disk blocks go back every ten minutes.

A cluster is a directory, `~/.blood-k8s/clusters/NAME`. `blood-k8s logs`
prints the VM's console. A daemon's log is at
`kubectl get --raw /api/v1/nodes/NAME/proxy/logs/kubelet.log`.

## Know before you use it

- Pods can reach services on your Mac's loopback, at 10.0.2.2. Don't run code
  you don't trust.
- The certificates last a year and are renewed by a `start` more than half a
  year after they were made. A VM that runs for a year without one stops
  working until it is restarted.

## License

[Apache-2.0](LICENSE). [NOTICE](NOTICE) says what else is in a cluster.
