#!/usr/bin/env python3
"""Builds the modules named in modules.txt into the kernel.

usage: modules.py set    turns their options on, and every other module off
       modules.py check  fails if the configuration lost one
"""
import re
import sys
from pathlib import Path


def plain(module):
    return module.replace("-", "_")


want = {plain(m) for m in Path("modules.txt").read_text().split()}
rule = re.compile(r"obj-\$\((CONFIG_\w+)\)\s*[+:]?=\s*(.*)")
options = {}  # of each module
for make in Path("linux-7.3").rglob("Makefile"):
    if make.parts[1] not in ("drivers", "net", "fs"):
        continue
    for m in rule.finditer(make.read_text().replace("\\\n", " ")):
        for o in m[2].split():
            if o.endswith(".o") and plain(o[:-2]) in want:
                options.setdefault(plain(o[:-2]), set()).add(m[1])
config = Path("build/.config")
text = config.read_text()
if sys.argv[1] == "set":
    chosen = set().union(*options.values())
    text = re.sub(r"^(CONFIG_\w+)=m$", lambda m: m[1] + ("=y" if m[1] in chosen else "=n"), text, flags=re.M)
    config.write_text(text)
else:
    on = set(re.findall(r"^(CONFIG_\w+)=y$", text, re.M))
    lost = [f"{m} {sorted(options.get(m, []))}" for m in sorted(want) if not options.get(m, set()) & on]
    if lost:
        sys.exit("not in the kernel: " + ", ".join(lost))
