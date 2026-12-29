# bloody-k8s

**A whole Kubernetes cluster on your Mac in 252 MiB of memory.** Real Kubernetes
v1.38.0, in a microVM of its own, that passes all 467 conformance tests. No
Docker, no VM to manage, no root. The command is `bks`.

```sh
bks create              # a cluster in 11 to 19 seconds; kubectl now points at it
kubectl get nodes
bks stop                # and `start`; what runs in it comes back in 7 seconds
bks delete
```

The name is for [Blood](https://github.com/anomalyco/blood), the language it is
written in.

## How light it is

An eighth of the memory of [K3s](https://k3s.io), the usual choice when Kubernetes has to
be small, in a VM of the same size on the same Mac; a seventh once nginx runs:

| | bloody-k8s | K3s in Lima, tuned to be light | K3s in Lima, as it comes |
|---|---:|---:|---:|
| Memory, empty cluster | **252 MiB** | 2,091 MiB | 3,078 MiB |
| Memory with an nginx pod | **309 MiB** | 2,156 MiB | 3,361 MiB |
| CPU, empty cluster (of one core) | **1.1%** | 6.4% | 7.5% |
| CPU with an nginx pod | **1.0%** | 7.4% | 10.0% |
| Disk of the cluster, empty | **9 MiB** | 1,175 MiB | 3,647 MiB |
| Disk of the cluster with nginx | **224 MiB** | 1,433 MiB | 3,918 MiB |
| Create, until DNS runs | **11 to 19 s** | 58 to 60 s | 30 to 45 s |

Measured on 29 December 2026 on an M5 Pro with 48 GB, one cluster at a time, by
`scripts/compare.sh`, which you can run yourself.

- bloody-k8s and the tuned K3s (v1.37.2, Alpine, without Traefik, ServiceLB and
  metrics-server) had 2 CPUs and 2 GiB. The other K3s (v1.37.4, Ubuntu) has what Lima gives
  it, 4 CPUs and 4 GiB, and runs those three too.
- Memory is what macOS charges to all processes of the cluster (`phys_footprint`): the
  cost to your Mac, not what Kubernetes counts inside. K3s itself needs less than
  its VM; much of the difference is probably memory that the VM doesn't give back.
- The memory of bloody-k8s leaves out its programs' code, which is in macOS's file cache
  and can be dropped at any time. What of it is in RAM came to about 120 MiB
  more with v1.36.6.
- bloody-k8s ran Kubernetes v1.38.0, while the Mac also did other work, which makes the
  time to create longer and less even. The K3s runs had the Mac to themselves.
- Memory and CPU are from one run each, the times from two or more, without downloads of
  VM images. Disk leaves out what clusters share: 150 MiB for bloody-k8s, Lima's image
  cache for K3s.
- Other distributions weren't measured. What needs Docker Desktop or another Linux VM on a
  Mac also pays for that VM.

## Why it is so light

- **The programs take no memory of the VM.** Kubernetes and containerd, 220 MB of
  code, run in place from a file on your Mac that is mapped into the VM. macOS keeps
  the pages in use in its file cache, once for all your clusters, and drops them when
  it needs the room.
- **Kubernetes is one process.** The API server, its database, the controllers,
  scheduler, kubelet, kube-proxy and the network policy controller share one Go
  runtime and one heap, in place of seven.
- **Memory goes back to macOS.** What the guest frees is returned within seconds. While
  the node is idle, it also gives up the file cache that it doesn't read back: an image
  pull doesn't cost you memory for the rest of the day.
- **The DNS server takes about 1 MB.** It is the only pod of a new cluster, so a new
  cluster pulls no image.
- **SQLite** (through [kine](https://github.com/k3s-io/kine)) in place of etcd.
- **Next to nothing underneath.** PID 1 is a Blood program of less than 1 MB, beside
  BusyBox. There is no init system, SSH, cloud-init or package manager.

## What you get

Kubernetes v1.38.0 with containerd, DNS, Services and NetworkPolicies. CSI drivers can
be installed. There is no load balancer, no storage class, no ingress controller and no
metrics server until you add one.

`bks help` lists the options.

- `--publish 8080:30080` makes a NodePort reachable at 127.0.0.1:8080.
- `--cpus` and `--memory` size the VM: 2 and 2048 MiB if you don't say. That is a limit,
  not what it takes.
- `--kubernetes v1.36.6` picks the version: v1.38.0, the default, or v1.36.6. Clusters
  of both can run side by side. A cluster keeps the version it was made with; to move
  to another, make a new one.
- `--nodes 3` makes a cluster of three VMs of that size, for what needs several nodes.
  The control plane stays in the first.

## Conformance

On 29 December 2026 bloody-k8s passed all 467 conformance tests of Kubernetes v1.38.0,
the disruptive ones included, on a cluster of two nodes. v1.36.6 passed its 443 earlier
that day, but its build has changed since, and that one has only passed the tests of
`scripts/test.sh`. bloody-k8s is not a certified
distribution: nobody has submitted the result to the CNCF. Run them yourself, in about 45
minutes, with [sonobuoy](https://github.com/vmware-tanzu/sonobuoy):

```sh
bks create conf --nodes 2 --cpus 4 --memory 8192
scripts/conformance.sh conf parallel
scripts/conformance.sh conf serial
```

## Build

There is no download yet. It needs macOS 15 or later on Apple Silicon, and:

- Blood 0.0.26 (in `~/.blood/bin`)
- `brew install llvm lld squashfs erofs-utils`
- [Bend](https://bend-lang.com) 2.0.40, for the VMM

```sh
scripts/kernel.sh             # once: the guest's Linux, out/kernel
scripts/kube.sh               # once: the newest Kubernetes as one process
scripts/kube.sh v1.36.6       # only if you want clusters of this version too
scripts/build.sh              # makes out/bks and the two programs beside it
scripts/test.sh               # every check, then real clusters of each version you built
```

`out/bks` finds `bend-vmm`, `bks-init`, `kernel` and a `kubernetes-VERSION.img` for
each version in its own directory: keep them together, and link to `bks` from your
`PATH`.

`scripts/kernel.sh` and `scripts/kube.sh` build in a pod, which keeps macOS from
seeing 100,000 source files. Each takes about five minutes the first time and
seconds after a small change. The pod is in a cluster of bloody-k8s, `kube-build`. For
the very first build there is none yet: point `BUILD_KUBECONFIG` at any cluster with
an arm64 node.

The first `create` downloads the guest's base disk and an empty data disk, about 7 MB,
and checks each against a SHA-256 in `app/assets.blood`.

## How it works

| Part | What it does |
|---|---|
| `plan/` | Every decision, without side effects: the boot as a list of steps, each daemon's flags, the manifests, when to give memory back |
| `guest/` | PID 1 in the VM: carries out the plan, restarts daemons, shuts down in order. The same program is the cluster's DNS server |
| `dns/` | What the DNS server answers, without side effects |
| `kernel/` | How the guest's Linux is configured |
| `kube/` | The program that runs Kubernetes' seven daemons in one process |
| `app/` | The `bks` command: downloads, the VM's life, your kubeconfig |

[bend-vmm](https://github.com/chenhunghan/bend-vmm) runs the VM on
Hypervisor.framework and gives it a network without root.

One node needs no overlay network, leader election or bootstrap tokens. Several share
a private network, with a plain route to the pods of each.

A cluster is a directory, `~/.bloody-k8s/clusters/NAME`. `bks logs`
prints the VM's console. A daemon's log is at
`kubectl get --raw /api/v1/nodes/NAME/proxy/logs/kubernetes.log`.

## Know before you use it

- It is new, and has only run on its author's Mac. Don't keep anything in it that you
  can't lose.
- When one part of Kubernetes crashes, all of it restarts. The pods keep running; the API
  is away for about four seconds.
- An idle cluster stays awake, at the memory and CPU above. `stop` one you don't need.
- The DNS server has no Corefile: there is no setting for other zones or resolvers.
- Pods can reach services on your Mac's loopback, at 10.0.2.2. Don't run code
  you don't trust.
- The certificates last a year and are renewed by a `start` more than half a
  year after they were made. A VM that runs for a year without one stops
  working until it is restarted.

## License

[Apache-2.0](LICENSE). [NOTICE](NOTICE) says what else is in a cluster and where it
comes from.
