#!/bin/sh
# Makes out/kernel: the guest's Linux, which can run programs in place from
# memory that the host maps from a file. About six minutes, and needs a checkout
# of bend-vk8s ($BEND_VK8S, or ~/bend-vk8s), whose configuration it starts from.
set -eu
cd "$(dirname "$0")/.."
. scripts/pod.sh kernel debian:trixie
mkdir "$work/in"
git -C "${BEND_VK8S:-$HOME/bend-vk8s}" show 29613e0:scripts/guest/hadron-arm64.config > "$work/in/hadron-arm64.config"
cp kernel/* "$work/in/"
tar -C "$work/in" -cf - . | pod tar -C /w -xf -
pod bash /w/build.sh /w
pod cat /w/Image.xz > "$work/kernel"
mv "$work/kernel" out/kernel
ls -l out/kernel
