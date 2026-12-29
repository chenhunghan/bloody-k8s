#!/usr/bin/env bash
# Measures one cluster of 2 CPUs and 2 GiB, the same way for each kind:
#   scripts/compare.sh bks          this; KUBERNETES=v1.36.6 for another version
#   scripts/compare.sh k3s          K3s in Lima, tuned to be light (scripts/k3s.yaml)
#   scripts/compare.sh k3s-default  K3s in Lima, Lima's own template and VM size
# Prints the seconds until the cluster's DNS runs, then memory and CPU after
# seven minutes empty and after four more with an nginx pod. Memory is what macOS
# charges to all processes of the cluster (phys_footprint), CPU the share of one
# core over the last $MINUTES (5, and 3 with nginx).
# With `time` after the kind it stops at the seconds. Take those from a second run: Lima
# downloads its VM image in the first.
# Run one at a time, with no other VM of Virtualization.framework running.
set -euo pipefail
cd "$(dirname "$0")/.."
kind=${1:?bks, k3s or k3s-default}
nginx=docker.io/library/nginx@sha256:6784fb0834aa7dbbe12e3d7471e69c290df3e6ba810dc38b34ae33d3c1c05f7d
K3S=v1.37.2+k3s1
name=compare${KUBERNETES:+-$(tr . - <<< "$KUBERNETES")}
now() { perl -MTime::HiRes=time -e 'print time'; }
case $kind in
  bks)
    dns=dns own="clusters/$name/ctl.sock" state=${BKS_HOME:-$HOME/.bloody-k8s}/clusters/$name
    config=$state/kubeconfig.yaml
    create() { out/bks create $name ${KUBERNETES:+--kubernetes $KUBERNETES}; }
    delete() { out/bks delete $name; } ;;
  k3s | k3s-default)
    dns=coredns own='limactl|com\.apple\.Virtualization\.VirtualMachine' state=$HOME/.lima/$name
    config=$state/copied-from-guest/kubeconfig.yaml
    files=$HOME/Library/Caches/bks-compare/$K3S
    if [ $kind = k3s ] && ! [ -e "$files/install.sh" ]; then
      mkdir -p "$files"
      (cd "$files"
      from=https://github.com/k3s-io/k3s/releases/download/${K3S/+/%2B}
      curl -fsSLO "$from/k3s-arm64"
      curl -fsSL "$from/sha256sum-arm64.txt" | grep ' k3s-arm64$' | shasum -a 256 -c - >&2
      curl -fsSL -o install.sh "https://raw.githubusercontent.com/k3s-io/k3s/${K3S/+/%2B}/install.sh")
    fi
    create() {
      if [ $kind = k3s ]; then limactl start --name=$name --tty=false --cpus 2 --memory 2 --set ".param.k3s=\"$files\"" scripts/k3s.yaml
      else limactl start --name=$name --tty=false template:k3s; fi
    }
    delete() { limactl delete -f $name; } ;;
  *) echo "unknown: $kind" >&2; exit 2 ;;
esac
processes() { pgrep -f "$own" | while read -r p; do case $(ps -o comm= -p "$p") in *bash|*zsh|*/sh) ;; *) echo "$p" ;; esac; done; }
memory() {
  for p in $(processes); do footprint -p "$p" 2>/dev/null | sed -n 's/.*phys_footprint: *//p' | head -1; done |
    awk '{ t += $1 * ($2 == "GB" ? 1024 : $2 == "KB" ? 1 / 1024 : 1) } END { printf "%.0f\n", t }'
}
cpu() { for p in $(processes); do ps -o time= -p "$p"; done | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; t += s } END { print t }'; }
phase() { # NAME SETTLE MINUTES
  sleep $(($2 * 60))
  local before; before=$(cpu)
  sleep $(($3 * 60))
  echo "$kind, $1: $(memory) MiB, $(echo "$before $(cpu) $3" | awk '{ printf "%.2f", ($2 - $1) / $3 / 0.6 }')% CPU, $(du -sm "$state" | cut -f1) MiB on disk"
}
k() { kubectl --kubeconfig "$config" --request-timeout=5s "$@"; }
[ -z "$(processes)" ] || { echo "already running: $(processes | tr '\n' ' ')" >&2; exit 1; }
trap 'delete >/dev/null 2>&1' EXIT
start=$(now)
create >&2
until [ "$(k -n kube-system get deployment $dns -o jsonpath='{.status.availableReplicas}' 2>/dev/null)" = 1 ]; do sleep 0.2; done
echo "$kind: $(k version | sed -n 's/Server Version: //p'), ready after $(echo "$start $(now)" | awk '{ printf "%.1f", $2 - $1 }') s"
[ "${2:-}" != time ] || exit 0
phase empty 2 "${MINUTES:-5}"
k create deployment nginx --image=$nginx >/dev/null
kubectl --kubeconfig "$config" wait --for=condition=Available deployment/nginx --timeout=180s >/dev/null
phase "with nginx" 1 3
