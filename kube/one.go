package main

// One process for the whole of Kubernetes on a node: kine (its database), the
// API server, the controller manager, the scheduler, the kubelet, kube-proxy
// and kube-router. Seven Go programs hold seven runtimes and seven copies of
// every package's start-up data; one holds one.
//
// PID 1 runs it as `kube-one DIR`. A component starts once DIR has a file with
// its name, one flag per line, so that PID 1 keeps the order of a boot. When a
// component ends, so does the process, and PID 1 starts all of it again. A file
// with only "-" is for a component this node does without.

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/cloudnativelabs/kube-router/v2/pkg/cmd"
	"github.com/cloudnativelabs/kube-router/v2/pkg/options"
	"github.com/k3s-io/kine/pkg/endpoint"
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

// The database outlives the API server, which writes to it to the end.
var (
	databaseContext, closeDatabase = context.WithCancel(context.Background())
	database                       sync.WaitGroup
)

// kine takes the socket to listen on and the SQLite file, and otherwise has the
// defaults of its own command.
func kine(args []string) error {
	if len(args) != 2 {
		return errors.New("want a socket and a database")
	}
	_, err := endpoint.Listen(databaseContext, endpoint.Config{
		WaitGroup:           &database,
		Listener:            args[0],
		Endpoint:            args[1],
		NotifyInterval:      5 * time.Second,
		EmulatedETCDVersion: "3.5.13",
		CompactInterval:     5 * time.Minute,
		CompactTimeout:      5 * time.Second,
		CompactMinRetain:    1000,
		CompactBatchSize:    1000,
		PollBatchSize:       500,
	})
	if err == nil {
		<-databaseContext.Done()
	}
	return err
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
		{"kine", false, kine},
		{"kube-apiserver", false, func(a []string) error { return execute(apiserver.NewAPIServerCommand(), a) }},
		{"kube-controller-manager", true, runControllers},
		{"kubelet", false, func(a []string) error { return execute(kubelet.NewKubeletCommand(ctx), a) }},
		{"kube-proxy", true, func(a []string) error { return execute(proxy.NewProxyCommand(), a) }},
		{"names", true, names},
		{"kube-router", true, router},
	}
	defer func() {
		closeDatabase()
		database.Wait()
	}()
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
		if string(text) == "-" {
			// PID 1 has found the API server of another node ready.
			api = api || next.name == "kube-apiserver"
			continue
		}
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
