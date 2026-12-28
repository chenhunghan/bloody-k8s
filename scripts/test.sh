#!/bin/sh
# Every check, then a real cluster: pods, DNS, Services, network policies, a
# published port, the internet, a restart and a deletion.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
blood check
blood test
scripts/build.sh

# In a directory of its own, but with the downloads the user has.
work=$(mktemp -d /tmp/bk-test.XXXXXX)
export BLOOD_K8S_HOME=$work/state KUBECONFIG=$work/kubeconfig
mkdir -p "$BLOOD_K8S_HOME"
if [ -d "$HOME/.blood-k8s/assets" ]; then cp -Rc "$HOME/.blood-k8s/assets" "$BLOOD_K8S_HOME/assets"; fi
clean() {
  code=$?
  if [ $code != 0 ]; then tail -20 "$BLOOD_K8S_HOME/clusters/t/console.log" || true; fi
  out/blood-k8s delete t >/dev/null 2>&1 || true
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

out/blood-k8s create t --port 18443 --publish 18080:30080
kubectl apply -f tests/workload.yaml >/dev/null
kubectl wait --for=condition=Ready pod --all --timeout=90s >/dev/null && ok "pods run"
soon "a pod reaches a Service by name" get client http://web
soon "a headless Service has the address of each pod" addresses web-pods.default.svc.cluster.local = 2
soon "an ExternalName is followed" addresses outside.default.svc.cluster.local -ge 1
soon "a policy keeps other pods out" refused other http://web
soon "a pod reaches the internet" get other http://example.com
soon "a policy keeps a pod in" refused client http://example.com
soon "the Mac reaches a published port" curl -fsS -o /dev/null http://127.0.0.1:18080
kubectl exec client -- sh -c 'echo kept > /data/file'
kubectl create configmap kept --from-literal=a=b >/dev/null

out/blood-k8s stop t
[ -z "$(pgrep -f "$BLOOD_K8S_HOME/clusters/t/ctl.sock")" ] || fail "stop leaves the VM running"
grep -q 'Power down' "$BLOOD_K8S_HOME/clusters/t/console.log" && ok "the VM shuts down by itself"
out/blood-k8s start t
[ "$(kubectl get configmap kept -o jsonpath='{.data.a}')" = b ] && ok "objects survive a restart"
soon "pods come back" get client http://web
soon "a volume survives a restart" sh -c '[ "$(kubectl exec client -- cat /data/file 2>/dev/null)" = kept ]'
soon "policies come back" refused other http://web

out/blood-k8s delete t
[ ! -e "$BLOOD_K8S_HOME/clusters/t" ] && ! kubectl config get-contexts blood-k8s-t >/dev/null 2>&1 && ok "delete leaves nothing"
echo "all passed"
