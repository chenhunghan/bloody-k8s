#!/bin/sh
# Prepares what a build needs beside Blood, LLVM and Bend: a musl sysroot for
# the guest's program (from Alpine's packages) and bend-vmm, each pinned.
set -eu
cd "$(dirname "$0")/.."
mkdir -p out

# This commit boots the XZ kernel directly and gives idle memory back better
# than the published main. It isn't on GitHub yet, so it comes from a local
# checkout.
VMM_COMMIT=fa4a6eb
VMM_SOURCE=${BEND_VMM:-$HOME/bend-vmm}
if [ "$(cat out/bend-vmm.commit 2>/dev/null)" != "$VMM_COMMIT" ]; then
  rm -rf out/bend-vmm-src
  git clone -q --no-checkout "$VMM_SOURCE" out/bend-vmm-src
  git -C out/bend-vmm-src checkout -q "$VMM_COMMIT"
  (cd out/bend-vmm-src && scripts/build.sh host/main.bend ../bend-vmm)
  echo "$VMM_COMMIT" > out/bend-vmm.commit
fi

if [ ! -d out/musl ]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/root"
  while read -r sum file; do
    curl -fsSL --retry 3 -o "$tmp/$file" "https://dl-cdn.alpinelinux.org/alpine/v3.22/main/aarch64/$file"
    echo "$sum  $tmp/$file" | shasum -a 256 -c - >/dev/null
    tar -xzf "$tmp/$file" -C "$tmp/root" 2>/dev/null
  done <<PINS
0224b985a055ef90324dee9a65c5683f28499f0798db23cae90b40ebba620772 gcc-14.2.0-r6.apk
08bc7264055d4ceca249e21f47875ccd7ae2dc7eaf49e235a83b1059e06d9089 linux-headers-6.14.2-r0.apk
9d100736f645f15c01da723c9bafd8a843ae847ef4334aa4c0f53405dcfa4dff musl-dev-1.2.5-r13.apk
PINS
  lib=$tmp/sysroot/usr/lib/aarch64-linux-musl
  mkdir -p "$lib" "$tmp/sysroot/usr/include"
  cp -R "$tmp/root/usr/include" "$tmp/sysroot/usr/include/aarch64-linux-musl"
  cp "$tmp"/root/usr/lib/*.a "$tmp"/root/usr/lib/*.o "$lib/"
  cp "$tmp"/root/usr/lib/gcc/*/*/crt*.o "$tmp"/root/usr/lib/gcc/*/*/libgcc*.a "$lib/"
  mv "$tmp/sysroot" out/musl
fi
