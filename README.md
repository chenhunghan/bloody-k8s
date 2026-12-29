# bloody-k8s

A small Kubernetes for your Mac: the control plane and a node in one
microVM, written in [Blood](https://github.com/anomalyco/blood). The goal is
the lightest Kubernetes distribution there is.

```sh
bks create              # a cluster named dev; kubectl now points at it
kubectl get nodes
bks stop                # and `start`; what runs in it comes back
bks delete
```

`bks help` lists the options. `--publish 8080:30080` makes a NodePort
reachable at 127.0.0.1:8080.

You get Kubernetes v1.36.6 with containerd, DNS, Services and
NetworkPolicies. There is no load balancer, no storage class and no metrics
server; CSI drivers can be installed.

A cluster has one node. `create --nodes 3` gives it two more, each a VM of its own
with the same CPUs and memory, for what needs several nodes. The control plane stays
in the first.

## How light it is

One cluster of each kind on the same M5 Pro at the same time, on 29 December
2026: two CPUs and 2 GiB each, 8 minutes empty and then 8 with one nginx pod.
Memory is what macOS charges to the cluster's processes at the end
(`phys_footprint`). CPU is the share of one core over the last six minutes. The
times are the medians of three.

| | bloody-k8s | bend-vk8s v1.36.6-b10d09b0 | less |
|---|---:|---:|---:|
| Memory, empty | **243 MB** | 529 MB | 54% |
| Memory with nginx | **271 MB** | 599 MB | 55% |
| CPU, empty | **1.5%** | 2.9% | 48% |
| CPU with nginx | **1.3%** | 2.0% | 38% |
| Create, until DNS is ready | **11.4 s** | 19.2 s | 41% |
| Stop, then start until a new pod runs | **6.5 s** | 17.0 s | 62% |
| Disk with nginx | 224 MB | **72 MB** | |
| Memory after 15 minutes without use | as above | **about 19 MiB** | |

This is one run of the memory and CPU. `scripts/idle.sh NAME 600` measures a cluster of yours.

- bend-vk8s puts a cluster that nobody uses to sleep, by default after 15 minutes, and
  wakes it at the next request. bloody-k8s has no such thing: `stop` a cluster you
  don't need.
- The programs' code isn't in the memory above. macOS holds the pages in use in its
  file cache (up to 200 MB, once for all clusters) and can drop them at any time.
  With the ones in RAM counted, the VMM with nginx takes 410 MB, and bend-vk8s's 600 MB
  (the resident size, a different measure from the table's).
- bend-vk8s's memory includes some 20 MB that macOS charges twice, which a newer
  bend-vmm, the one used here, avoids.
- An image takes more disk here than in bend-vk8s, whose clusters share one
  image store.

## Build

It needs macOS 15 or later on Apple Silicon, and:

- Blood 0.0.25 (in `~/.blood/bin`)
- `brew install llvm lld squashfs erofs-utils`
- [Bend](https://bend-lang.com) 2.0.40, which builds
  [bend-vmm](https://github.com/chenhunghan/bend-vmm) from GitHub (or from the
  checkout `$BEND_VMM`)
- a checkout of [bend-vk8s](https://github.com/chenhunghan/bend-vk8s) in
  `~/bend-vk8s` (or `$BEND_VK8S`)

```sh
scripts/kernel.sh             # once: the guest's Linux, out/kernel
scripts/kube.sh               # once: Kubernetes as one process, out/programs.img
scripts/build.sh              # makes out/bks and the two programs beside it
scripts/test.sh               # every check, then a real cluster; about a minute
```

`out/bks` finds `bend-vmm`, `bks-init`, `kernel` and `programs.img`
in its own directory: keep the five together, and link to it from your `PATH`.

`scripts/kernel.sh` and `scripts/kube.sh` build in a pod, which keeps macOS from
seeing 100,000 source files. Each takes about four minutes the first time and
seconds after a small change. The pod is in a bloody-k8s cluster, `kube-build`. For the
very first build there is none yet: point `BUILD_KUBECONFIG` at any cluster with
an arm64 node.

The first `create` downloads the guest's base disk and an empty data disk (about
7 MB) from a [bend-vk8s](https://github.com/chenhunghan/bend-vk8s) release and
checks each against a SHA-256 in `app/assets.blood`.

## How it works

| Part | What it does |
|---|---|
| `plan/` | Every decision, without side effects: the boot as a list of steps, each daemon's flags, the manifests, when to give memory back |
| `guest/` | PID 1 in the VM: carries out the plan, restarts daemons, shuts down in order. The same program is the cluster's DNS server |
| `dns/` | What the DNS server answers, without side effects |
| `kernel/` | How the guest's Linux differs from bend-vk8s's |
| `kube/` | The program that runs Kubernetes' seven daemons in one process |
| `app/` | The `bks` command: downloads, the VM's life, your kubeconfig |

[bend-vmm](https://github.com/chenhunghan/bend-vmm) runs the VM on
Hypervisor.framework and gives it a network without root.

What keeps it small:

- The VM runs containerd and Kubernetes in place from a file on your Mac, mapped into its
  memory. Their code, 200 MB, takes no memory of the VM: macOS keeps the pages in
  use in its file cache, once for all clusters, and drops them when it needs the room.
- kine, the API server, controllers, scheduler, kubelet, kube-proxy and the network
  policy controller are one process with one Go heap.
- The DNS server is the only pod. It takes about 1 MB, as it is PID 1's own program and
  reads the names from a file that the Kubernetes process writes. A new cluster pulls no
  image.
- SQLite (through kine) in place of etcd.
- One node needs no overlay network, leader election or bootstrap tokens. Several share
  a private network, with a plain route to the pods of each.
- Memory the guest frees goes back to macOS. While the node is idle, PID 1
  also shrinks the page cache to what the node reads back. Freed disk blocks go back every ten minutes.

A cluster is a directory, `~/.bloody-k8s/clusters/NAME`. `bks logs`
prints the VM's console. A daemon's log is at
`kubectl get --raw /api/v1/nodes/NAME/proxy/logs/kubernetes.log`.

## Conformance

@@CONF@@

This is not a certification. `scripts/conformance.sh NAME parallel`, then `serial`,
runs them again in about 40 minutes, on a cluster of `--nodes 2`. It needs
[sonobuoy](https://github.com/vmware-tanzu/sonobuoy).

## Know before you use it

- When one part of Kubernetes crashes, all of it restarts. The pods keep running; the API is away for about four seconds.
- The DNS server has no Corefile: there is no setting for other zones or resolvers.
- Pods can reach services on your Mac's loopback, at 10.0.2.2. Don't run code
  you don't trust.
- The certificates last a year and are renewed by a `start` more than half a
  year after they were made. A VM that runs for a year without one stops
  working until it is restarted.

## License

[Apache-2.0](LICENSE). [NOTICE](NOTICE) says what else is in a cluster.
