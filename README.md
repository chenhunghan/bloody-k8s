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

## How light it is

One cluster of each kind on the same M5 Pro at the same time, on 28 December
2026: two CPUs and 2 GiB each, 12 minutes empty and then 12 with one nginx pod.
Memory is what macOS charges to the cluster's processes at the end
(`phys_footprint`). CPU is the share of one core over the last ten minutes.

| | blood-k8s | bend-vk8s v1.36.6-b10d09b0 |
|---|---:|---:|
| Memory, empty | **477 MB** | 541 MB |
| CPU, empty | **1.0%** | 1.8% |
| Memory with nginx | **520 MB** | 611 MB |
| CPU with nginx | **1.4%** | 2.0% |
| Disk of an empty cluster | 10 MiB | **5 MiB** |

This is one run. `scripts/idle.sh NAME 600` measures a cluster of yours. An image
takes more disk here than in bend-vk8s, whose clusters share one image store.

## Build

It needs macOS 15 or later on Apple Silicon, and:

- Blood 0.0.25 (in `~/.blood/bin`)
- `brew install llvm lld`, to link the guest's program for Linux
- [Bend](https://bend-lang.com) 2.0.40 and a checkout of
  [bend-vmm](https://github.com/chenhunghan/bend-vmm) in `~/bend-vmm` (or
  `$BEND_VMM`) that has commit `fa4a6eb`
- a checkout of [bend-vk8s](https://github.com/chenhunghan/bend-vk8s) in
  `~/bend-vk8s` (or `$BEND_VK8S`), and `brew install squashfs`, to build
  Kubernetes

```sh
scripts/kube.sh               # once: Kubernetes as one process, out/node.img
scripts/build.sh              # makes out/blood-k8s and the two programs beside it
scripts/test.sh               # every check, then a real cluster; about a minute
```

`out/blood-k8s` finds `bend-vmm`, `blood-k8s-init` and `node.img` in its own
directory: keep the four together, and link to it from your `PATH`.

`scripts/kube.sh` builds Kubernetes inside a blood-k8s cluster, `kube-build`, in
about four minutes, and in seconds after a change to `kube/`. The cluster itself
runs the kernel and disks of the release, so the first build needs an
`out/node.img` to boot with: copy the release's from `~/.blood-k8s/assets`.

The first `create` downloads the guest's kernel and disks (about 75 MB) from a
[bend-vk8s](https://github.com/chenhunghan/bend-vk8s) release and checks each
against a SHA-256 in `app/assets.blood`.

## How it works

| Part | What it does |
|---|---|
| `plan/` | Every decision, without side effects: the boot as a list of steps, each daemon's flags, the manifests, when to give memory back |
| `guest/` | PID 1 in the VM: carries out the plan, restarts daemons, shuts down in order |
| `kube/` | The program that runs Kubernetes' seven daemons in one process |
| `app/` | The `blood-k8s` command: downloads, the VM's life, your kubeconfig |

[bend-vmm](https://github.com/chenhunghan/bend-vmm) runs the VM on
Hypervisor.framework and gives it a network without root.

What keeps it small:

- kine, the API server, controllers, scheduler, kubelet, kube-proxy and the network
  policy controller are one process with one Go heap. CoreDNS is the only pod, and it
  runs a binary the node already has, so a new cluster pulls no image.
- SQLite (through kine) in place of etcd.
- One node needs no overlay network, leader election or bootstrap tokens.
- Memory the guest frees goes back to macOS. While the node is idle, PID 1
  also shrinks the page cache to what the node reads back. Freed disk blocks go back every ten minutes.

A cluster is a directory, `~/.blood-k8s/clusters/NAME`. `blood-k8s logs`
prints the VM's console. A daemon's log is at
`kubectl get --raw /api/v1/nodes/NAME/proxy/logs/kubernetes.log`.

## Know before you use it

- When one part of Kubernetes crashes, all of it restarts. The pods keep running; the API is away for some ten seconds.
- Pods can reach services on your Mac's loopback, at 10.0.2.2. Don't run code
  you don't trust.
- The certificates last a year and are renewed by a `start` more than half a
  year after they were made. A VM that runs for a year without one stops
  working until it is restarted.

## License

[Apache-2.0](LICENSE). [NOTICE](NOTICE) says what else is in a cluster.
