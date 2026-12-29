#!/usr/bin/env python3
"""Adds packages of another project to the Kubernetes tree.

usage: vendor.py TREE PACKAGES VERSION

PACKAGES has a line `IMPORT_PATH DIRECTORY` for everything it is made of.
VERSION is that of the project itself.
What Kubernetes has already is used as Kubernetes has it.
"""
import re
import sys
from pathlib import Path

tree, packages = (Path(a) for a in sys.argv[1:3])


def go_version(module):
    file = module / "go.mod"
    found = file.exists() and re.search(r"(?m)^go ([\d.]+)", file.read_text())
    return found[1] if found else None


def numbers(version):
    return [int(n) for n in version.split(".")]


vendor = tree / "vendor"
listing = vendor / "modules.txt"
modules = listing.read_text()
known = set(modules.splitlines())
extra = {}
for line in packages.read_text().splitlines():
    package, directory = line.split(" ", 1)
    # Packages new in versions of these that only this project would use.
    if package in known or package.startswith(("google.golang.org/", "go.opentelemetry.io/")) or (tree / "staging/src" / package).is_dir():
        continue
    directory = Path(directory)
    root = next(d for d in (directory, *directory.parents) if (d / "go.mod").exists() or "@" in d.name)
    inside = directory.relative_to(root).as_posix()
    module = package if inside == "." else package.removesuffix("/" + inside)
    extra.setdefault((module, root), []).append(package)
    target = vendor / package
    target.mkdir(parents=True, exist_ok=True)
    for file in directory.iterdir():
        if file.is_file() and not file.name.endswith(("_test.go", ".mod", ".sum")):
            (target / file.name).write_bytes(file.read_bytes())
for (module, root), names in sorted(extra.items()):
    version = root.name.partition("@")[2] or sys.argv[3]
    go = go_version(root)
    # Go refuses a module that asks for more than it is, needed or not.
    modules += f"# {module} {version}\n" + (f"## go {min(go, go_version(tree), key=numbers)}\n" if go else "") + "\n".join(sorted(names)) + "\n"
listing.write_text(modules)
print("added", sum(map(len, extra.values())), "packages")
