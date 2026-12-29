#!/bin/sh
# Every check, then a real cluster: pods, DNS, Services, network policies, a
# published port, the internet, a restart and a deletion. Then one of two nodes.
# usage: test.sh [VERSION], by default every version that is built, at the same time.
set -eu
cd "$(dirname "$0")/.."
if [ "${1:-}" != cluster ]; then
  export PATH="$HOME/.blood/bin:$PATH"
  blood check
  blood test
  scripts/build.sh
  logs=$(mktemp -d) port=18443 running=
  trap 'rm -rf "$logs"' EXIT
  for v in ${1:-$(ls kube | grep '^v1')}; do
    [ -n "${1:-}" ] || [ -e "out/kubernetes-$v.img" ] || { echo "not built, so not tested: $v"; continue; }
    (code=0; sh scripts/test.sh cluster "$v" "$port" >"$logs/$v" 2>&1 || code=$?; sed "s/^/$v  /" "$logs/$v"; exit $code) &
    running="$running $!" port=$((port + 10))
  done
  code=0
  for p in $running; do wait "$p" || code=1; done
  [ -n "$running" ] || code=1
  [ $code = 0 ] && echo "all passed"
  exit $code
fi
version=$2 port=$3 web=$(($3 + 1))

# In a directory of its own, but with the downloads the user has.
work=$(mktemp -d /tmp/bk-test.XXXXXX)
export BKS_HOME=$work/state KUBECONFIG=$work/kubeconfig
mkdir -p "$BKS_HOME"
if [ -d "$HOME/.bloody-k8s/assets" ]; then cp -Rc "$HOME/.bloody-k8s/assets" "$BKS_HOME/assets"; fi
clean() {
  code=$?
  if [ $code != 0 ]; then tail -20 "$BKS_HOME/clusters/t/console.log" || true; fi
  out/bks delete t >/dev/null 2>&1 || true
  rm -rf "$work"
  exit $code
}
trap clean EXIT

ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; exit 1; }
get() { kubectl exec "$1" -- wget -qO- -T 3 "$2" >/dev/null 2>&1; }
# Policies and endpoints take a moment to follow a change.
soon() { what=$1; shift; for _ in 1 2 3 4 5 6 7 8 9 10; do if "$@"; then ok "$what"; return; fi; sleep 1; done; fail "$what"; }
refused() { ! get "$@"; }
# How many IPv4 addresses a name has, as a pod sees it.
addresses() { [ "$(kubectl exec other -- nslookup -type=a "$1" 2>/dev/null | sed 1,2d | grep -c '^Address: [0-9.]*$')" "$2" "$3" ]; }

out/bks create t --kubernetes "$version" --port "$port" --publish "$web:30080"
[ "$(kubectl get node t -o jsonpath='{.status.nodeInfo.kubeletVersion}')" = "$version" ] && ok "the node runs $version" || fail "the node runs $version"
kubectl apply -f tests/workload.yaml >/dev/null
kubectl wait --for=condition=Ready pod --all --timeout=90s >/dev/null && ok "pods run" || fail "pods run"
soon "a pod reaches a Service by name" get client http://web
soon "a headless Service has the address of each pod" addresses web-pods.default.svc.cluster.local = 2
soon "an ExternalName is followed" addresses outside.default.svc.cluster.local -ge 1
soon "a policy keeps other pods out" refused other http://web
soon "a pod reaches the internet" get other http://example.com
soon "a policy keeps a pod in" refused client http://example.com
soon "the Mac reaches a published port" curl -fsS -o /dev/null "http://127.0.0.1:$web"
kubectl exec client -- sh -c 'echo kept > /data/file'
kubectl create configmap kept --from-literal=a=b >/dev/null

out/bks stop t
[ -z "$(pgrep -f "$BKS_HOME/clusters/t/ctl.sock")" ] || fail "stop leaves the VM running"
grep -q 'Power down' "$BKS_HOME/clusters/t/console.log" && ok "the VM shuts down by itself" || fail "the VM shuts down by itself"
out/bks start t
[ "$(kubectl get configmap kept -o jsonpath='{.data.a}')" = b ] && ok "objects survive a restart" || fail "objects survive a restart"
soon "pods come back" get client http://web
soon "a volume survives a restart" sh -c '[ "$(kubectl exec client -- cat /data/file 2>/dev/null)" = kept ]'
soon "policies come back" refused other http://web

out/bks delete t
[ ! -e "$BKS_HOME/clusters/t" ] && ! kubectl config get-contexts bks-t >/dev/null 2>&1 && ok "delete leaves nothing" || fail "delete leaves nothing"

out/bks create t --kubernetes "$version" --port "$port" --nodes 2 --memory 1536 --publish "$web:30080"
[ "$(kubectl get nodes --no-headers | grep -c ' Ready ')" = 2 ] && ok "both nodes are ready" || fail "both nodes are ready"
kubectl apply -f tests/nodes.yaml >/dev/null
kubectl rollout status daemonset/web --timeout=90s >/dev/null
kubectl wait --for=condition=Ready pod/client --timeout=90s >/dev/null
# From the Mac, or from the second node by the name that the first one's DNS
# server has, the Service leads to a pod on either node.
both() { for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do "$@" 2>/dev/null; done | sort -u | tr '\n' ' ' | grep -qx 't t-2 '; }
soon "a pod reaches the pods of both nodes" both kubectl exec client -- wget -qO- -T 3 http://web
soon "the Mac reaches the pods of both nodes" both curl -fsS -m 3 "http://127.0.0.1:$web"
kubectl logs client >/dev/null && ok "the API server reaches the second kubelet" || fail "the API server reaches the second kubelet"
out/bks stop t
[ -z "$(pgrep -f "$BKS_HOME/clusters/t/")" ] || fail "stop leaves a VM running"
out/bks start t
kubectl rollout status daemonset/web --timeout=90s >/dev/null
soon "both nodes come back" both kubectl exec client -- wget -qO- -T 3 http://web
out/bks delete t
