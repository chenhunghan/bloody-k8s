#!/usr/bin/env bash
# Runs the Kubernetes conformance tests on a running cluster, with sonobuoy.
#   scripts/conformance.sh NAME parallel   those that can run side by side
#   scripts/conformance.sh NAME serial     those that must run alone
#   scripts/conformance.sh NAME full       all, one at a time, as for a certification
#   scripts/conformance.sh NAME 'REGEX'    the tests with such a name
# Give the cluster room: --cpus 8 --memory 8192. The results go to
# out/conformance. Fails unless every selected test passed.
set -euo pipefail
cd "$(dirname "$0")/.."
name=$1 part=${2:-full}
sonobuoy=${SONOBUOY:-sonobuoy}
KUBECONFIG=$(out/blood-k8s kubeconfig "$name"); export KUBECONFIG
case $part in
  full) select=(--mode certified-conformance) ;;
  parallel) select=(--e2e-focus '\[Conformance\]' --e2e-skip '\[Serial\]|\[Disruptive\]' --plugin-env e2e.E2E_PARALLEL=true) ;;
  serial) select=(--e2e-focus '\[(Serial|Disruptive)\].*\[Conformance\]|\[Conformance\].*\[(Serial|Disruptive)\]') ;;
  *) select=(--e2e-focus "$part") ;;
esac
kubectl -n kube-system rollout status deployment/dns --timeout=120s
version=$(kubectl version -o json | python3 -c 'import json, sys; print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')
"$sonobuoy" delete --wait > /dev/null 2>&1 || true
start=$(date +%s)
"$sonobuoy" run "${select[@]}" --plugin e2e --kubernetes-version "$version" --wait="${MINUTES:-600}"
mkdir -p out/conformance
archive=$("$sonobuoy" retrieve out/conformance | tail -1)
echo "$part: $(( ($(date +%s) - start) / 60 )) minutes, $archive"
results=$("$sonobuoy" results "$archive")
echo "$results"
"$sonobuoy" results "$archive" --mode detailed | python3 -c '
import json, sys
for line in sys.stdin:
    try: test = json.loads(line)
    except ValueError: continue
    if test.get("status") == "failed": print("FAILED:", test.get("name"))'
grep -q '^Status: passed' <<< "$results" && grep -q '^Failed: 0' <<< "$results" && ! grep -q '^Passed: 0' <<< "$results"
