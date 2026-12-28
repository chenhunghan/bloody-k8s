# Sourced: gives the scripts that build the guest a Linux pod to build in, which
# keeps macOS from seeing the tens of thousands of files of a source tree.
# usage: . scripts/pod.sh NAME IMAGE
# It leaves $work, a directory for the script, and a function `pod COMMAND...`
# that runs a command in the pod, whose /w stays for the next build. The pod is
# in the blood-k8s cluster kube-build (`out/blood-k8s delete kube-build` removes
# it), or in the cluster of $BUILD_KUBECONFIG: any with an arm64 node will do.
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [ -n "${BUILD_KUBECONFIG:-}" ]; then cp "$BUILD_KUBECONFIG" "$work/kubeconfig"; else
  home=${BLOOD_K8S_HOME:-$HOME/.blood-k8s}
  export KUBECONFIG="$work/kubeconfig"
  if [ ! -d "$home/clusters/kube-build" ]; then out/blood-k8s create kube-build --cpus 8 --memory 12288
  elif ! out/blood-k8s list | grep -q '^kube-build[[:space:]]*running'; then out/blood-k8s start kube-build; fi
  cp "$home/clusters/kube-build/kubeconfig.yaml" "$work/kubeconfig"
fi
export KUBECONFIG="$work/kubeconfig" COPYFILE_DISABLE=1 pod_name=$1
pod() { kubectl exec -i "$pod_name" -- "$@"; }
kubectl apply -f - <<POD
apiVersion: v1
kind: Pod
metadata: {name: $1}
spec:
  terminationGracePeriodSeconds: 0
  containers:
  - {name: c, image: "$2", command: [sleep, infinity], volumeMounts: [{name: w, mountPath: /w}]}
  volumes: [{name: w, hostPath: {path: /var/lib/blood-k8s/volumes/$1, type: DirectoryOrCreate}}]
POD
kubectl wait --for=condition=Ready "pod/$1" --timeout=300s
