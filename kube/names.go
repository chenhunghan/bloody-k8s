package main

// The names of the cluster's Services, for the DNS server in the guest's
// program (see dns/zone.blood for the format). This process already follows
// Services for kube-proxy, so the DNS server needs no Kubernetes client: it
// reads a file, which is replaced whenever a name changes.

import (
	"errors"
	"fmt"
	"net"
	"os"
	"sort"
	"strings"
	"time"

	v1 "k8s.io/api/core/v1"
	discovery "k8s.io/api/discovery/v1"
	"k8s.io/apimachinery/pkg/api/meta"
	"k8s.io/apimachinery/pkg/labels"
	"k8s.io/apiserver/pkg/server"
	"k8s.io/client-go/informers"
	"k8s.io/client-go/kubernetes"
	"k8s.io/client-go/tools/cache"
	"k8s.io/client-go/tools/clientcmd"
)

func reverse(ip string) string {
	a := net.ParseIP(ip).To4()
	if a == nil {
		return ""
	}
	return fmt.Sprintf("%d.%d.%d.%d.in-addr.arpa", a[3], a[2], a[1], a[0])
}

// records has a line per DNS record, sorted, as the DNS specification for
// Kubernetes and CoreDNS have them.
func records(spaces []*v1.Namespace, services []*v1.Service, slices []*discovery.EndpointSlice) string {
	lines := map[string]bool{}
	add := func(format string, a ...any) { lines[strings.ToLower(fmt.Sprintf(format, a...))] = true }
	full := func(name, space string) string { return name + "." + space + ".svc.cluster.local" }
	for _, n := range spaces {
		add("NS %s.svc.cluster.local", n.Name)
		add("NS %s.pod.cluster.local", n.Name)
	}
	headless, taken := map[string]bool{}, map[string]bool{}
	for _, s := range services {
		name := full(s.Name, s.Namespace)
		if s.Spec.Type == v1.ServiceTypeExternalName {
			add("CNAME %s %s", name, strings.TrimSuffix(s.Spec.ExternalName, "."))
			continue
		}
		add("NS %s", name)
		ip := s.Spec.ClusterIP
		if ip == v1.ClusterIPNone {
			headless[name] = true
			continue
		}
		if net.ParseIP(ip).To4() == nil {
			continue
		}
		taken[ip] = true
		add("A %s %s", name, ip)
		add("PTR %s %s", reverse(ip), name)
		for _, p := range s.Spec.Ports {
			add("SRV %s %d %s", name, p.Port, name)
			if p.Name != "" {
				add("SRV _%s._%s.%s %d %s", p.Name, p.Protocol, name, p.Port, name)
			}
		}
	}
	for _, slice := range slices {
		service := slice.Labels[discovery.LabelServiceName]
		if service == "" || slice.AddressType != discovery.AddressTypeIPv4 {
			continue
		}
		name := full(service, slice.Namespace)
		for _, e := range slice.Endpoints {
			if e.Conditions.Ready != nil && !*e.Conditions.Ready {
				continue
			}
			for _, ip := range e.Addresses {
				host := strings.ReplaceAll(ip, ".", "-")
				if e.Hostname != nil && *e.Hostname != "" {
					host = *e.Hostname
				}
				host += "." + name
				add("A %s %s", host, ip)
				if !taken[ip] {
					add("PTR %s %s", reverse(ip), host)
				}
				if !headless[name] {
					continue
				}
				add("A %s %s", name, ip)
				for _, p := range slice.Ports {
					if p.Port == nil {
						continue
					}
					add("SRV %s %d %s", name, *p.Port, host)
					if p.Name != nil && *p.Name != "" && p.Protocol != nil {
						add("SRV _%s._%s.%s %d %s", *p.Name, *p.Protocol, name, *p.Port, host)
					}
				}
			}
		}
	}
	sorted := make([]string, 0, len(lines))
	for l := range lines {
		// The kind of a record is in upper case, its names in lower.
		kind, rest, _ := strings.Cut(l, " ")
		sorted = append(sorted, strings.ToUpper(kind)+" "+rest+"\n")
	}
	sort.Strings(sorted)
	return strings.Join(sorted, "")
}

// strip drops what records has no use for.
func strip(o any) (any, error) {
	if m, err := meta.Accessor(o); err == nil {
		m.SetManagedFields(nil)
		m.SetAnnotations(nil)
	}
	return o, nil
}

// names keeps the file args[1] up to date, as the user of the kubeconfig args[0].
func names(args []string) error {
	if len(args) != 2 {
		return errors.New("want a kubeconfig and a file")
	}
	config, err := clientcmd.BuildConfigFromFlags("", args[0])
	if err != nil {
		return err
	}
	client, err := kubernetes.NewForConfig(config)
	if err != nil {
		return err
	}
	ctx := server.SetupSignalContext()
	factory := informers.NewSharedInformerFactoryWithOptions(client, 0, informers.WithTransform(strip))
	spaces, services, slices := factory.Core().V1().Namespaces(), factory.Core().V1().Services(), factory.Discovery().V1().EndpointSlices()
	changed := make(chan struct{}, 1)
	change := func() {
		select {
		case changed <- struct{}{}:
		default:
		}
	}
	for _, i := range []cache.SharedIndexInformer{spaces.Informer(), services.Informer(), slices.Informer()} {
		if _, err := i.AddEventHandler(cache.ResourceEventHandlerFuncs{
			AddFunc:    func(any) { change() },
			UpdateFunc: func(any, any) { change() },
			DeleteFunc: func(any) { change() },
		}); err != nil {
			return err
		}
	}
	factory.Start(ctx.Done())
	factory.WaitForCacheSync(ctx.Done())
	change()
	last := ""
	for {
		select {
		case <-ctx.Done():
			return nil
		case <-changed:
		}
		a, err1 := spaces.Lister().List(labels.Everything())
		b, err2 := services.Lister().List(labels.Everything())
		c, err3 := slices.Lister().List(labels.Everything())
		if err := errors.Join(err1, err2, err3); err != nil {
			return err
		}
		if text := records(a, b, c); text != last {
			// Its reader must never see half of it.
			if err := os.WriteFile(args[1]+".new", []byte(text), 0o644); err != nil {
				return err
			}
			if err := os.Rename(args[1]+".new", args[1]); err != nil {
				return err
			}
			last = text
		}
		// Changes come in bursts.
		time.Sleep(50 * time.Millisecond)
	}
}
