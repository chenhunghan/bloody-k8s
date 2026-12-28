package main

// One process for the whole of Kubernetes on a node: the API server, the
// controller manager, the scheduler, the kubelet, kube-proxy and kube-router.
// Six Go programs hold six runtimes and six copies of every package's start-up
// data; one holds one.
//
// PID 1 runs it as `kube-one DIR`. A component starts once DIR has a file with
// its name, one flag per line, so that PID 1 keeps the order of a boot. When a
// component ends, so does the process, and PID 1 starts all of it again.

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/cloudnativelabs/kube-router/v2/pkg/cmd"
	"github.com/cloudnativelabs/kube-router/v2/pkg/options"
	"github.com/spf13/cobra"
	"github.com/spf13/pflag"
	"k8s.io/apiserver/pkg/server"
	apiserver "k8s.io/kubernetes/cmd/kube-apiserver/app"
	proxy "k8s.io/kubernetes/cmd/kube-proxy/app"
	kubelet "k8s.io/kubernetes/cmd/kubelet/app"
)

// Commands read the process's own arguments when given nil.
func execute(command *cobra.Command, args []string) error {
	command.SetArgs(append([]string{}, args...))
	command.SilenceErrors = true
	return command.Execute()
}

func router(args []string) error {
	flags := pflag.NewFlagSet("kube-router", pflag.ContinueOnError)
	config := options.NewKubeRouterConfig()
	config.AddFlags(flags)
	if err := flags.Parse(args); err != nil {
		return err
	}
	r, err := cmd.NewKubeRouterDefault(config)
	if err != nil {
		return err
	}
	return r.Run()
}

// apiReady waits for the API server beside it: the others give up without one.
func apiReady(ctx context.Context) {
	client := http.Client{
		Timeout:   2 * time.Second,
		Transport: &http.Transport{TLSClientConfig: &tls.Config{InsecureSkipVerify: true}, DisableKeepAlives: true},
	}
	for ctx.Err() == nil {
		if r, err := client.Get("https://127.0.0.1:6443/readyz"); err == nil {
			r.Body.Close()
			if r.StatusCode == http.StatusOK {
				return
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
}

type component struct {
	name     string
	needsAPI bool
	run      func([]string) error
}

func one(dir string) error {
	ctx := server.SetupSignalContext()
	waiting := []component{
		{"kube-apiserver", false, func(a []string) error { return execute(apiserver.NewAPIServerCommand(), a) }},
		{"kube-controller-manager", true, runControllers},
		{"kubelet", false, func(a []string) error { return execute(kubelet.NewKubeletCommand(ctx), a) }},
		{"kube-proxy", true, func(a []string) error { return execute(proxy.NewProxyCommand(), a) }},
		{"kube-router", true, router},
	}
	ended := make(chan error, len(waiting))
	api := false
	for len(waiting) > 0 && ctx.Err() == nil {
		next := waiting[0]
		text, err := os.ReadFile(filepath.Join(dir, next.name))
		if errors.Is(err, os.ErrNotExist) || err == nil && len(text) == 0 {
			select {
			case err := <-ended:
				return err
			case <-ctx.Done():
			case <-time.After(20 * time.Millisecond):
			}
			continue
		}
		if err != nil {
			return err
		}
		waiting = waiting[1:]
		if next.needsAPI && !api {
			apiReady(ctx)
			api = true
		}
		go func() {
			err := next.run(strings.Split(strings.TrimSpace(string(text)), "\n"))
			ended <- fmt.Errorf("%s ended: %w", next.name, err)
		}()
		// Commands register flags and options in tables of the process.
		time.Sleep(200 * time.Millisecond)
	}
	err := <-ended
	if ctx.Err() != nil {
		return nil
	}
	return err
}
