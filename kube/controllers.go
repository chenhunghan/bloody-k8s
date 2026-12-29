package main

import (
	"fmt"
	"slices"

	"github.com/spf13/pflag"
	utilfeature "k8s.io/apiserver/pkg/util/feature"
	"k8s.io/client-go/rest"
	"k8s.io/component-base/logs"
	logsapi "k8s.io/component-base/logs/api/v1"
	cm "k8s.io/kubernetes/cmd/kube-controller-manager/app"
	cmoptions "k8s.io/kubernetes/cmd/kube-controller-manager/app/options"
	sched "k8s.io/kubernetes/cmd/kube-scheduler/app"
	schedoptions "k8s.io/kubernetes/cmd/kube-scheduler/app/options"
)

func parseFlags(name string, sets map[string]*pflag.FlagSet, args []string) error {
	flags := pflag.NewFlagSet(name, pflag.ContinueOnError)
	for _, set := range sets {
		flags.AddFlagSet(set)
	}
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 0 {
		return fmt.Errorf("unexpected positional argument to %s", name)
	}
	return nil
}

// The controller manager and the scheduler start together: they share a table of
// feature gates, which must be set once.
func runControllers(args []string) error {
	split := slices.Index(args, "--")
	if split <= 0 || split == len(args)-1 {
		return fmt.Errorf("missing controller or scheduler arguments")
	}
	manager, err := cmoptions.NewKubeControllerManagerOptions()
	if err != nil {
		return err
	}
	scheduler := schedoptions.NewOptions()
	all, disabled, aliases := cm.KnownControllers(), cm.ControllersDisabledByDefault(), cm.ControllerAliases()
	if err := parseFlags("kube-controller-manager", manager.Flags(all, disabled, aliases).FlagSets, args[:split]); err != nil {
		return err
	}
	if err := parseFlags("kube-scheduler", scheduler.Flags.FlagSets, args[split+1:]); err != nil {
		return err
	}
	rest.SetDefaultWarningHandler(rest.NoWarnings{})
	if err := manager.ComponentGlobalsRegistry.Set(); err != nil {
		return err
	}
	logs.InitLogs()
	defer logs.FlushLogs()
	if err := logsapi.ValidateAndApply(manager.Logs, utilfeature.DefaultFeatureGate); err != nil {
		return err
	}
	ctx := signalContext()
	m, err := manager.Config(ctx, all, disabled, aliases)
	if err != nil {
		return fmt.Errorf("controller manager configuration: %w", err)
	}
	s, engine, err := sched.Setup(ctx, scheduler)
	if err != nil {
		return fmt.Errorf("scheduler configuration: %w", err)
	}
	countFeatures()
	manager.ComponentGlobalsRegistry.AddMetrics()
	completed := m.Complete()
	done := make(chan error, 2)
	go func() { done <- cm.Run(ctx, completed) }()
	go func() { done <- sched.Run(ctx, s, engine) }()
	err = <-done
	if ctx.Err() != nil {
		<-done
		return nil
	}
	if err == nil {
		return fmt.Errorf("unexpected component exit")
	}
	return err
}
