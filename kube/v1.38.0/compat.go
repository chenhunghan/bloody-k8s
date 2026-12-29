package main

import (
	"k8s.io/apiserver/pkg/server/signals"
	utilfeature "k8s.io/apiserver/pkg/util/feature"
	featuremetrics "k8s.io/component-base/metrics/prometheus/feature"
)

// What differs between the versions of Kubernetes.
var signalContext = signals.SetupSignalContext

func countFeatures() {
	utilfeature.DefaultMutableFeatureGate.AddMetrics(featuremetrics.RecordFeatureInfo)
}
