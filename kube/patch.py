#!/usr/bin/env python3
"""Lets the prepared Kubernetes tree run its commands in one process.

usage: patch.py TREE MAIN_GO

Four things assume one command per process: the signal handler panics when it
is set up twice, logging refuses a second configuration, the program picks its
command by name, and the CSI volume plugin has one node name for all of it.

One change to kine isn't about that: see below.
"""
import sys
from pathlib import Path

tree, main = Path(sys.argv[1]), Path(sys.argv[2])


def replace(path, old, new):
    text = path.read_text()
    if new in text and (old in new or old not in text):
        return  # done by an earlier run
    if text.count(old) != 1:
        sys.exit(f"patch.py: {path} is not the source this was written for")
    path.write_text(text.replace(old, new))


staging = tree / "staging/src/k8s.io"
signal = staging / "apiserver/pkg/server/signal.go"
replace(signal, "func SetupSignalContext() context.Context {\n\tclose(onlyOneSignalHandler) // panics when called twice\n",
        "func SetupSignalContext() context.Context { return sharedSignalContext() }\n\n"
        "var sharedSignalContext = sync.OnceValue(newSignalContext)\n\n"
        "func newSignalContext() context.Context {\n\tclose(onlyOneSignalHandler)\n")
replace(signal, '\t"os/signal"\n', '\t"os/signal"\n\t"sync"\n')
# The first component's logging configuration holds for all.
logs = staging / "component-base/logs/api/v1/options.go"
replace(logs, '\t"errors"\n', "")
replace(logs,
        '\t\t\treturn errors.New("logging configuration was already applied earlier, changing it is not allowed")\n',
        "\t\t\treturn nil\n")
replace(main, "func main(){\n",
        'func main(){\nif filepath.Base(os.Args[0]) == "kube-one" && len(os.Args) == 2 {\n'
        "\tif err := one(os.Args[1]); err != nil { fmt.Fprintln(os.Stderr, err); os.Exit(1) }\n\treturn\n}\n")
# The CSI volume plugin keeps the node's name and its handler of new drivers for
# the whole process. The controller manager has the plugin too, but no node:
# after it, the kubelet could neither become ready nor register a driver.
replace(tree / "pkg/volume/csi/csi_plugin.go",
        "\tnim = nodeinfomanager.NewNodeInfoManager(host.GetNodeName(), host, migratedPlugins)\n\tPluginHandler.csiPlugin = p\n",
        "\tif _, ok := host.(volume.KubeletVolumeHost); ok {\n"
        "\t\tnim = nodeinfomanager.NewNodeInfoManager(host.GetNodeName(), host, migratedPlugins)\n"
        "\t\tPluginHandler.csiPlugin = p\n\t}\n")
# bend-vk8s lets the API server's resources share one connection to the database,
# but only at the path it has there. One each is 60, and 20 MB.
replace(staging / "apiserver/pkg/storage/storagebackend/factory/etcd3.go",
        '"unix:///var/lib/vcluster/kine.sock"', '"unix:///var/lib/bloody-k8s/kine.sock"')
# kine answers a read that finds nothing with the revision of a moment later. A
# watch from there never tells of a key made in between. Read again at that very
# revision, and answer with it.
kine = tree / "vendor/github.com/k3s-io/kine/pkg/logstructured"
replace(kine / "logstructured.go",
        "\trev, event, err := l.get(ctx, key, rangeEnd, limit, revision, false, keysOnly)\n\tif event == nil {\n",
        "\trev, event, err := l.get(ctx, key, rangeEnd, limit, revision, false, keysOnly)\n"
        "\tif err == nil && event == nil && revision == 0 {\n"
        "\t\tif rev, err = l.log.CurrentRevision(ctx); err == nil {\n"
        "\t\t\t_, event, err = l.get(ctx, key, rangeEnd, limit, rev, false, keysOnly)\n\t\t}\n\t}\n"
        "\tif event == nil {\n")
replace(kine / "logstructured.go",
        "\t\tif rrev, rkvs, rerr := l.List(ctx, prefix, startKey, limit, rev, keysOnly); rerr == nil {\n\t\t\treturn rrev, rkvs, rerr\n",
        "\t\tif _, rkvs, rerr := l.List(ctx, prefix, startKey, limit, rev, keysOnly); rerr == nil {\n\t\t\treturn rev, rkvs, rerr\n")
# Of two writes at once the older one may end last. The revision stays the
# newer's, or a read at it would be one of the future.
replace(kine / "sqllog/sql.go", "\ts.currentRev.Store(rev)\n",
        "\tfor old := s.currentRev.Load(); old < rev && !s.currentRev.CompareAndSwap(old, rev); old = s.currentRev.Load() {\n\t}\n")
