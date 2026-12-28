#!/bin/sh
# Builds out/blood-k8s (the command) and out/blood-k8s-init (the guest's PID 1).
set -eu
cd "$(dirname "$0")/.."
scripts/setup.sh
export PATH="$HOME/.blood/bin:$PATH"
prefix=${HOMEBREW_PREFIX:-/opt/homebrew}
mkdir -p out/cc
# Blood calls its linker driver `clang`; Apple's can't link for Linux.
cat > out/cc/clang <<CC
#!/bin/sh
exec "$prefix/opt/llvm/bin/clang" --ld-path="$(ls "$prefix"/opt/lld*/bin/ld.lld | head -1)" "\$@"
CC
chmod +x out/cc/clang
BLOOD_CC=$PWD/out/cc/clang BLOOD_MUSL_SYSROOT=$PWD/out/musl \
  blood build guest.main --release --target aarch64-unknown-linux-musl -o out/blood-k8s-init
blood build app.main --release -o out/blood-k8s
