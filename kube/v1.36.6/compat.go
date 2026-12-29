package main

import (
	"k8s.io/apiserver/pkg/server"
	utilfeature "k8s.io/apiserver/pkg/util/feature"
)

// What differs between the versions of Kubernetes.
var signalContext = server.SetupSignalContext

func countFeatures() { utilfeature.DefaultMutableFeatureGate.AddMetrics() }
