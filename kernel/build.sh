#!/bin/bash
# Builds the guest's kernel: Linux, in the pod that scripts/kernel.sh starts.
# usage: build.sh DIR, which has kernel/* and bend-vk8s's hadron-arm64.config
# and modules.txt. Leaves DIR/Image.xz.
set -euo pipefail
cd "$1"
export DEBIAN_FRONTEND=noninteractive
if ! command -v ld.lld >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq make clang llvm lld bc bison flex libelf-dev libssl-dev openssl perl python3 kmod cpio xz-utils curl >/dev/null 2>&1
fi
get() { [ -e "$2" ] || { curl -fsSL --retry 3 -o "$2.new" "$1" && echo "$3  $2.new" | sha256sum -c --quiet && mv "$2.new" "$2"; }; }
get https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.tar.xz linux.txz 87363c24f10e06321eb362765521094e94471f6bff8bce2d6b3e40f39f004953
get https://raw.githubusercontent.com/kairos-io/hadron/v0.6.3/files/kernel/cloud-arm64.config cloud.config 68f7bb05781caaa474ffe2b0ca4d95935cfe425f8668e0a8cee0dbf62a19db49
[ -e linux-7.3/Makefile ] || tar -xJf linux.txz
python3 patch.py
export KBUILD_BUILD_TIMESTAMP='Thu Oct 22 12:36:20 UTC 2026' KBUILD_BUILD_USER=bloody-k8s KBUILD_BUILD_HOST=arm64 KBUILD_BUILD_VERSION=1
mkdir -p build
args=(-C linux-7.3 O="$PWD/build" ARCH=arm64 LLVM=1 LOCALVERSION=)
cat cloud.config hadron-arm64.config config > build/.config
make "${args[@]}" olddefconfig >/dev/null
# What bend-vk8s loads as modules is built in: a module only fits the kernel
# it was built with, and the guest's disk has those of another.
python3 modules.py set
make "${args[@]}" olddefconfig >/dev/null
for c in ZONE_DEVICE FS_DAX OF_PMEM BLK_DEV_PMEM ND_CLAIM EROFS_FS; do grep -q "^CONFIG_$c=y" build/.config || { echo "no CONFIG_$c"; exit 1; }; done
python3 modules.py check

make "${args[@]}" -j"$(nproc)" Image > make.log 2>&1 || { grep -E 'error|Error' make.log | head -20; exit 1; }
# The VMM decodes a dictionary of up to 2 MiB.
xz --lzma2=preset=9e,dict=2MiB --check=crc32 --stdout build/arch/arm64/boot/Image > Image.xz
sha256sum Image.xz
