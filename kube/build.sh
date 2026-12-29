#!/bin/bash
# Builds Kubernetes for the node: Linux, in the pod that scripts/kube.sh starts.
# usage: build.sh DIR VERSION, with kube/* in DIR. Leaves DIR/VERSION/kube-one.
set -euo pipefail
cd "$1"
version=$2 out=$PWD/$2
. "$version/source"
KINE=c56253a9ac18635d00239f7d760dbcdce6bdc9bb
ROUTER=6e325beb97be4c653d9a79b04c45c02ed44d84d9
# The toolchain and the modules outlive the pod too.
export GOMODCACHE=$PWD/modules
toolchain=$GOMODCACHE/golang.org/toolchain@v0.0.1-$GO.linux-arm64
[ -x "$toolchain/bin/go" ] || GOTOOLCHAIN=$GO go version
export GOTOOLCHAIN=local PATH=$PWD/zig:$toolchain/bin:$PATH
get() { # FILE SHA256 URL
  echo "$2  $1" | sha256sum -c --quiet 2>/dev/null && return
  curl -fsSL --retry 3 -o "$1" "$3"
  echo "$2  $1" | sha256sum -c --quiet
}
if ! command -v patch >/dev/null || ! command -v xz >/dev/null; then
  apt-get update -qq
  apt-get install -y -qq patch xz-utils >/dev/null 2>&1
fi
if [ ! -x zig/zig ]; then
  get zig.txz a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795 https://ziglang.org/download/0.17.1/zig-aarch64-linux-0.17.1.tar.xz
  mkdir -p zig
  tar -xJf zig.txz -C zig --strip-components=1
fi

tree=$out/kubernetes
# The sources, with the patches: made anew when one of those changes.
wanted=$(cat "$version/source" "$version/kubernetes.patch" kine.patch kube-router.patch vendor.py | sha256sum)
if [ "$(cat "$out/ready" 2>/dev/null)" != "$wanted" ]; then
  rm -rf "$tree" "$out/kine" "$out/kube-router" "$out/ready"
  get "$version.tgz" "$SHA256" "https://codeload.github.com/kubernetes/kubernetes/tar.gz/$COMMIT"
  get kine.tgz 1c2f3050fd6b42d5a96af5906a8803f4885e05271bb065b001767a7c568f744c "https://codeload.github.com/loft-sh/kine/tar.gz/$KINE"
  get kube-router.tgz 4f2dc17552eb95e16d9ce00f64f2db4d88e78874e20f763e0989432f26565567 "https://codeload.github.com/cloudnativelabs/kube-router/tar.gz/$ROUTER"
  mkdir -p "$tree" "$out/kine" "$out/kube-router"
  tar -xzf "$version.tgz" -C "$tree" --strip-components=1
  tar -xzf kine.tgz -C "$out/kine" --strip-components=1
  tar -xzf kube-router.tgz -C "$out/kube-router" --strip-components=1
  patch -s -E -p1 -d "$tree" < "$version/kubernetes.patch"
  patch -s -p1 -d "$out/kine" < kine.patch
  patch -s -p1 -d "$out/kube-router" < kube-router.patch
  # Only routing uses it, and the node has no use for its YAML decoder.
  rm "$out/kube-router/pkg/utils/base64.go"
  # A module may ask for a newer Go than this Kubernetes, just to list it.
  packages() { (cd "$1" && GOTOOLCHAIN=auto GOFLAGS=-mod=mod GOOS=linux GOARCH=arm64 CGO_ENABLED=1 go list -deps -f '{{if not .Standard}}{{.ImportPath}} {{.Dir}}{{end}}' "$2"); }
  packages "$out/kine" ./pkg/endpoint > "$out/packages"
  python3 vendor.py "$tree" "$out/packages" v0.14.16
  packages "$out/kube-router" ./pkg/cmd > "$out/packages"
  python3 vendor.py "$tree" "$out/packages" v2.12.0
  # Only the toolchain is needed from here on, and the disk of the pod is small.
  chmod -R u+w modules
  find modules -mindepth 1 -maxdepth 1 ! -name golang.org -exec rm -rf {} +
  rm -rf "$out/kine" "$out/kube-router"
  echo "$wanted" > "$out/ready"
fi
main=$tree/cmd/bloody-k8s
mkdir -p "$main/kubectl" "$main/kubeadm"
cp main.go one.go names.go controllers.go "$version/compat.go" "$main/"
for name in kubectl kubeadm; do
  sed -e "s/^package main/package $name/" -e 's/^func main()/func Main()/' "$tree/cmd/$name/$name.go" > "$main/$name/main.go"
  grep -q '^func Main()' "$main/$name/main.go"
done

export GOENV=off GOFLAGS= GOPROXY=off GOOS=linux GOARCH=arm64 GOCACHE=$out/objects GOTMPDIR=$out/tmp CGO_ENABLED=1
export CC="zig cc -target aarch64-linux-musl -dynamic" CGO_LDFLAGS="-O2 -g0"
export CGO_CFLAGS="-DSQLITE_USE_ALLOCA=1 -DSQLITE_DEFAULT_WAL_AUTOCHECKPOINT=128 -DSQLITE_DEFAULT_JOURNAL_SIZE_LIMIT=655360 -g0 -O2"
for other in v1*/objects; do [ "$other" = "$version/objects" ] || rm -rf "$other"; done
rm -rf "$out/tmp"
mkdir -p "$out/tmp"
cd "$tree"
# Go's own linker can't take SQLite's table of system calls. For another, it
# asks to export every symbol, 50 MB of names that nothing looks up.
cat > "$out/link" <<'LINK'
#!/bin/bash
for a; do shift; [ "$a" = -rdynamic ] || set -- "$@" "$a"; done
exec zig cc -target aarch64-linux-musl -dynamic "$@"
LINK
chmod +x "$out/link"
minor=${version#v1.}
flags="-s -w -linkmode=external"
for package in k8s.io/client-go/pkg/version k8s.io/component-base/version; do
  for set in "gitVersion=$version" gitMajor=1 "gitMinor=${minor%.*}" "gitCommit=$COMMIT" gitTreeState=dirty "buildDate=$DATE"; do
    flags+=" -X $package.$set"
  done
done
flags+=" -X github.com/cloudnativelabs/kube-router/v2/pkg/version.Version=v2.12.0 -X github.com/cloudnativelabs/kube-router/v2/pkg/version.BuildDate=2026-11-02T01:03:46Z"
# Without debug information, which the linker would drop, the objects fit the disk.
go build -mod=vendor -buildvcs=false -trimpath -tags=selinux,notest,grpcnotrace,datadog.no_waf \
  "-ldflags=$flags -I /lib/ld-musl-aarch64.so.1 -extld=$out/link -extldflags=-s" \
  "-gcflags=all=-l -dwarf=false" -gcflags=std=-dwarf=false -o "$out/kube-one" ./cmd/bloody-k8s
sha256sum "$out/kube-one"
