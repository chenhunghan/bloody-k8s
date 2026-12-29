#!/bin/sh
# Makes out/kernel: the guest's Linux, which can run programs in place from
# memory that the host maps from a file. About six minutes. It starts from the
# configuration of bend-vk8s.
set -eu
cd "$(dirname "$0")/.."
. scripts/pod.sh kernel debian:trixie
mkdir "$work/in"
curl -fsSL --retry 3 -o "$work/in/hadron-arm64.config" https://raw.githubusercontent.com/chenhunghan/bend-vk8s/29613e096dd5102acae82438c162d48d35394686/scripts/guest/hadron-arm64.config
echo "fb93131b9cfee94412049070bdc41d4cb067a2c98f60be56a42b922ebaa2cb29  $work/in/hadron-arm64.config" | shasum -a 256 -c - >/dev/null
cp kernel/* "$work/in/"
tar -C "$work/in" -cf - . | pod tar -C /w -xf -
pod bash /w/build.sh /w
pod cat /w/Image.xz > "$work/kernel"
mv "$work/kernel" out/kernel
ls -l out/kernel
