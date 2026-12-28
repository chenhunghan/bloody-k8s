#!/usr/bin/env python3
"""Lets the prepared Kubernetes tree run its commands in one process.

usage: patch.py TREE MAIN_GO

Three things assume one command per process: the signal handler panics when it
is set up twice, logging refuses a second configuration, and the program picks
its command by name.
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
