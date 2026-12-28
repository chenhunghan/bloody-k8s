#!/bin/bash
# Builds kube-one from source: Linux, in the pod that scripts/kube.sh starts.
# usage: build.sh DIR, which has multicall.c, repo.tar and the rest of kube/
set -euo pipefail
cd "$1"
KUBERNETES=1b2171b110bb2a2542e1322035c6583ec86eb976
KINE=c56253a9ac18635d00239f7d760dbcdce6bdc9bb
# The toolchain and the modules outlive the pod too.
export GOTOOLCHAIN=go1.26.10 GOMODCACHE=$PWD/modules PATH=$PWD/zig:$PATH

if [ ! -x multicall ]; then
  apt-get update -qq
  apt-get install -y -qq clang xz-utils >/dev/null 2>&1
  curl -fsSL --retry 3 -o zig.txz https://ziglang.org/download/0.17.1/zig-aarch64-linux-0.17.1.tar.xz
  echo "a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795  zig.txz" | sha256sum -c --quiet
  mkdir -p zig repo
  tar -xJf zig.txz -C zig --strip-components=1
  tar -xf repo.tar -C repo
  curl -fsSL --retry 3 -o kine.tgz "https://codeload.github.com/loft-sh/kine/tar.gz/$KINE"
  curl -fsSL --retry 3 -o k8s.tgz "https://codeload.github.com/kubernetes/kubernetes/tar.gz/$KUBERNETES"
  clang -O1 -w -o multicall multicall.c -lpthread -lm -ldl
fi
tree=$PWD/work/kubernetes-$KUBERNETES
if [ ! -e ready ]; then
  # bend-vk8s's changes to Kubernetes, and its way to link kube-router and
  # CoreDNS into the same program. It checks each source it changes.
  rm -rf work dns kine
  mkdir dns
  (cd repo && ../multicall shared-source ../k8s.tgz ../work && ../multicall dns-source "$tree" ../dns && ../multicall kine-source ../kine.tgz ../kine)
  (cd "kine/kine-$KINE" && GOFLAGS=-mod=readonly GOOS=linux GOARCH=arm64 CGO_ENABLED=1 \
    go list -deps -f '{{if not .Standard}}{{.ImportPath}} {{.Dir}}{{end}}' ./pkg/endpoint) > kine.packages
  python3 vendor.py "$tree" kine.packages
  touch ready
fi
cp one.go "$tree/cmd/vk8s-multicall/one.go"
python3 patch.py "$tree" dns/dns/entry/main.go

export GOENV=off GOFLAGS= GOPROXY=off GOOS=linux GOARCH=arm64 GOCACHE=$PWD/objects CGO_ENABLED=1
export CC="zig cc -target aarch64-linux-musl -dynamic" CGO_CFLAGS="$(cat kine/cflags) -O2" CGO_LDFLAGS="-O2 -g0"
out=$PWD
cd "$tree"
# Go's own linker can't take SQLite's table of system calls. For another, it
# asks to export every symbol, 50 MB of names that nothing looks up.
cat > "$out/link" <<'LINK'
#!/bin/bash
for a; do shift; [ "$a" = -rdynamic ] || set -- "$@" "$a"; done
exec zig cc -target aarch64-linux-musl -dynamic "$@"
LINK
chmod +x "$out/link"
flags=$(sed 's/-linkmode=internal/-linkmode=external/' "$out/work/ldflags")
go build -mod=vendor -buildvcs=false -trimpath -tags=selinux,notest,grpcnotrace,datadog.no_waf \
  "-ldflags=$flags -I /lib/ld-musl-aarch64.so.1 -extld=$out/link -extldflags=-s" -overlay="$out/dns/dns/overlay.json" \
  -gcflags=all=-l -gcflags=std= -o "$out/kube-one" ./cmd/vk8s-multicall
sha256sum "$out/kube-one"
