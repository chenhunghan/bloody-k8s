#!/bin/sh
# Makes out/node.img: the node disk of the pinned release with Kubernetes as
# the one process of kube/one.go. Kubernetes is built in a blood-k8s cluster
# named kube-build, which keeps macOS from seeing its 30,000 files. The cluster
# stays for the next build, which takes seconds; `out/blood-k8s delete
# kube-build` removes it.
# Needs Bend and a checkout of bend-vk8s ($BEND_VK8S, or ~/bend-vk8s), whose
# host/multicall.bend prepares the source, and brew install squashfs.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
source=${BEND_VK8S:-$HOME/bend-vk8s}
commit=29613e0
home=${BLOOD_K8S_HOME:-$HOME/.blood-k8s}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export KUBECONFIG="$work/kubeconfig"

if [ ! -d "$home/clusters/kube-build" ]; then out/blood-k8s create kube-build --cpus 8 --memory 12288
elif ! out/blood-k8s list | grep -q '^kube-build .*running'; then out/blood-k8s start kube-build; fi
cp "$home/clusters/kube-build/kubeconfig.yaml" "$KUBECONFIG"
kubectl apply -f - <<POD
apiVersion: v1
kind: Pod
metadata: {name: builder}
spec:
  terminationGracePeriodSeconds: 0
  containers:
  - {name: c, image: "golang:1.26-bookworm", command: [sleep, infinity], volumeMounts: [{name: w, mountPath: /w}]}
  volumes: [{name: w, hostPath: {path: /var/lib/blood-k8s/volumes/w, type: DirectoryOrCreate}}]
POD
kubectl wait --for=condition=Ready pod/builder --timeout=300s

mkdir "$work/in"
git clone -q --no-checkout "$source" "$work/vk8s"
git -C "$work/vk8s" archive -o "$work/in/repo.tar" "$commit" host scripts/guest src/guest
mkdir "$work/repo"
tar -xf "$work/in/repo.tar" -C "$work/repo"
(cd "$work/repo" && bend host/multicall.bend -o "$work/in/multicall.c")
cp kube/one.go kube/patch.py kube/build.sh "$work/in/"
tar -C "$work/in" -cf - . | kubectl exec -i builder -- tar -C /w -xf -
kubectl exec builder -- bash /w/build.sh /w

unsquashfs -q -n -d "$work/node" "$home"/assets/*/node.img
kubectl exec builder -- gzip -1c /w/kube-one | gunzip > "$work/node/kubelet"
chmod 755 "$work/node/kubelet"
rm -f "$work/node.img"
mksquashfs "$work/node" "$work/node.img" -comp xz -Xbcj arm64 -b 1M -no-fragments -no-xattrs -all-root \
  -all-time 0 -mkfs-time 0 -no-exports -quiet -no-progress
mv "$work/node.img" "$root/out/node.img"
ls -l "$root/out/node.img"
