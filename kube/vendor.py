#!/usr/bin/env python3
"""Adds kine's packages to the prepared Kubernetes tree.

usage: vendor.py TREE PACKAGES

PACKAGES has a line `IMPORT_PATH DIRECTORY` for everything kine is made of.
What Kubernetes has already is used as Kubernetes has it.
"""
import re
import sys
from pathlib import Path

tree, packages = (Path(a) for a in sys.argv[1:])
vendor = tree / "vendor"
listing = vendor / "modules.txt"
modules = listing.read_text()
if "# github.com/k3s-io/kine " in modules:
    sys.exit()
known = set(modules.splitlines())
extra = {}
for line in packages.read_text().splitlines():
    package, directory = line.split(" ", 1)
    # Packages new in versions of these that only kine would use.
    if package in known or package.startswith(("google.golang.org/", "go.opentelemetry.io/")) or (tree / "staging/src" / package).is_dir():
        continue
    directory = Path(directory)
    root = next(d for d in (directory, *directory.parents) if (d / "go.mod").exists())
    inside = directory.relative_to(root).as_posix()
    module = package if inside == "." else package.removesuffix("/" + inside)
    extra.setdefault((module, root), []).append(package)
    target = vendor / package
    target.mkdir(parents=True, exist_ok=True)
    for file in directory.iterdir():
        if file.is_file() and not file.name.endswith(("_test.go", ".mod", ".sum")):
            (target / file.name).write_bytes(file.read_bytes())
for (module, root), names in sorted(extra.items()):
    version = root.name.partition("@")[2] or "v0.14.16"
    go = re.search(r"(?m)^go ([\d.]+)", (root / "go.mod").read_text())
    modules += f"# {module} {version}\n## go {go[1]}\n" + "\n".join(sorted(names)) + "\n"
listing.write_text(modules)
print("added", sum(map(len, extra.values())), "packages")
