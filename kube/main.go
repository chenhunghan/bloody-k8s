package main

import (
	"fmt"
	"os"
	"path/filepath"

	"k8s.io/kubernetes/cmd/bloody-k8s/kubeadm"
	"k8s.io/kubernetes/cmd/bloody-k8s/kubectl"
)

// One program for the node, which its name tells what to do.
func main() {
	switch name := filepath.Base(os.Args[0]); {
	case name == "kube-one" && len(os.Args) == 2:
		if err := one(os.Args[1]); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	case name == "kubectl":
		kubectl.Main()
	case name == "kubeadm":
		kubeadm.Main()
	default:
		os.Exit(64)
	}
}
