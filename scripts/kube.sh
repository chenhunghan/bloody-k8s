#!/bin/sh
# Makes out/programs.img: what runs on the node, with Kubernetes as the one
# process of kube/one.go. The rest (containerd, runc, the CNI plugins) comes from
# a bend-vk8s release. The first build takes about four minutes, one after a
# change to kube/ takes seconds.
# Needs Bend, for bend-vk8s's program that prepares the source, and brew install squashfs erofs-utils.
set -eu
cd "$(dirname "$0")/.."
. scripts/pod.sh builder golang:1.26-bookworm
commit=29613e096dd5102acae82438c162d48d35394686
release=https://github.com/chenhunghan/bend-vk8s/releases/download/v1.36.6-b10d09b0
node=7b3bb26f26867b221ac3b849fe7b004405449940fc7d6cc16f75824a3018677e

mkdir "$work/in" "$work/repo"
git clone -q --no-checkout --filter=blob:none "${BEND_VK8S:-https://github.com/chenhunghan/bend-vk8s}" "$work/vk8s"
git -C "$work/vk8s" archive -o "$work/in/repo.tar" "$commit" host scripts/guest src/guest
tar -xf "$work/in/repo.tar" -C "$work/repo"
(cd "$work/repo" && bend host/multicall.bend -o "$work/in/multicall.c")
cp kube/* "$work/in/"
tar -C "$work/in" -cf - . | pod tar -C /w -xf -
pod bash /w/build.sh /w

if ! echo "$node  out/node.tgz" | shasum -a 256 -c - >/dev/null 2>&1; then
  curl -fsSL --retry 3 -o out/node.tgz "$release/node.img.tgz"
  echo "$node  out/node.tgz" | shasum -a 256 -c -
fi
tar -xzf out/node.tgz -C "$work" node.img
unsquashfs -q -n -d "$work/programs" "$work/node.img"
# What only bend-vk8s uses.
rm -f "$work"/programs/kine "$work"/programs/etcdctl "$work"/programs/vk8s-*
pod gzip -1c /w/kube-one | gunzip > "$work/programs/kubelet"
ln -sf kubelet "$work/programs/kubectl"
chmod 755 "$work/programs/kubelet"
# Not compressed, and each file in whole pages of its own: the guest maps them
# in place. The VMM takes whole units of 2 MiB.
mkfs.erofs --quiet -b4096 -T0 --all-root -x-1 -Enoinline_data -U clear "$work/programs.img" "$work/programs"
size=$(stat -f %z "$work/programs.img")
truncate -s $(((size + 2097151) / 2097152 * 2097152)) "$work/programs.img"
# macOS keeps the file compressed on its disk, which a mapping doesn't notice.
ditto --noclone --hfsCompression "$work/programs.img" out/programs.new
mv out/programs.new out/programs.img
echo "out/programs.img: $(du -m out/programs.img | cut -f1) MiB on disk"
