#!/bin/sh
# Makes out/kubernetes-VERSION.img: what runs on the node, with Kubernetes as the
# one process of kube/one.go. usage: kube.sh [VERSION], a directory of kube/, by
# default the newest. containerd comes from its own release, the rest (runc, the
# CNI plugins) from one that NOTICE names. The first build takes about five minutes, one after a
# change to kube/ takes seconds. Needs brew install squashfs erofs-utils.
set -eu
cd "$(dirname "$0")/.."
version=${1:-$(ls kube | grep '^v1' | sort -V | tail -1)}
[ -f "kube/$version/source" ] || { echo "kube/ has only $(ls kube | grep '^v1' | tr '\n' ' ')" >&2; exit 1; }
. scripts/pod.sh builder golang:1.26-bookworm
release=https://github.com/chenhunghan/bend-vk8s/releases/download/v1.36.6-b10d09b0
node=7b3bb26f26867b221ac3b849fe7b004405449940fc7d6cc16f75824a3018677e
# Kubernetes 1.38 needs 2.2.7 or later, for variables that aren't UTF-8.
containerd=https://github.com/containerd/containerd/releases/download/v2.2.10/containerd-static-2.2.10-linux-arm64.tar.gz
containerd_sum=6070f675c85cc24434d8e27979e6dba28650a5ebe3173573cf45256477496986
image=out/kubernetes-$version.img

tar -C kube -cf - . | pod tar -C /w -xf -
pod bash /w/build.sh /w "$version"

get() { # FILE SHA256 URL
  echo "$2  $1" | shasum -a 256 -c - >/dev/null 2>&1 && return
  curl -fsSL --retry 3 -o "$1" "$3"
  echo "$2  $1" | shasum -a 256 -c -
}
get out/node.tgz "$node" "$release/node.img.tgz"
get out/containerd.tgz "$containerd_sum" "$containerd"
tar -xzf out/node.tgz -C "$work" node.img
unsquashfs -q -n -d "$work/programs" "$work/node.img"
# What this node doesn't use.
rm -f "$work"/programs/kine "$work"/programs/etcdctl "$work"/programs/kube-router "$work"/programs/vk8s-*
rm "$work/programs/ctr" "$work/programs/containerd"
tar -xzf out/containerd.tgz -C "$work/programs" --strip-components=1 bin/containerd bin/containerd-shim-runc-v2 bin/ctr
pod gzip -1c "/w/$version/kube-one" | gunzip > "$work/programs/kubelet"
ln -sf kubelet "$work/programs/kubectl"
chmod 755 "$work/programs/kubelet"
# Not compressed, and each file in whole pages of its own: the guest maps them
# in place. The VMM takes whole units of 2 MiB.
mkfs.erofs --quiet -b4096 -T0 --all-root -x-1 -Enoinline_data -U clear "$work/programs.img" "$work/programs"
size=$(stat -f %z "$work/programs.img")
truncate -s $(((size + 2097151) / 2097152 * 2097152)) "$work/programs.img"
# macOS keeps the file compressed on its disk, which a mapping doesn't notice.
ditto --noclone --hfsCompression "$work/programs.img" "$image.new"
mv "$image.new" "$image"
echo "$image: $(du -m "$image" | cut -f1) MiB on disk"
