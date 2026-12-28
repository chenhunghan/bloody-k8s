#!/usr/bin/env python3
"""Checks that a watch tells of an object made as the watch opens.

usage: watches.py KUBECONFIG [SECONDS]

Opens watches that begin with what there is, each on one ConfigMap that is made
at about the same moment. Fails if a watch never tells of its ConfigMap. Before
kube/patch.py's change to kine that was about one in 3,000. At most 90 seconds
at a time: more connections than the Mac has ports for look like failures.
"""
import base64
import concurrent.futures
import http.client
import json
import random
import ssl
import subprocess
import sys
import tempfile
import threading
import time

WORKERS = 12
config = json.loads(subprocess.check_output(
    ["kubectl", "--kubeconfig", sys.argv[1], "config", "view", "--raw", "--minify", "-o", "json"]))
user, cluster = config["users"][0]["user"], config["clusters"][0]["cluster"]
tls = ssl.create_default_context(cadata=base64.b64decode(cluster["certificate-authority-data"]).decode())
with tempfile.NamedTemporaryFile() as pair:
    pair.write(base64.b64decode(user["client-certificate-data"]) + b"\n" + base64.b64decode(user["client-key-data"]))
    pair.flush()
    tls.load_cert_chain(pair.name)
host = cluster["server"].split("//")[1]
PATH = "/api/v1/namespaces/default/configmaps"
WATCH = PATH + ("?watch=1&sendInitialEvents=true&resourceVersionMatch=NotOlderThan&allowWatchBookmarks=true"
                "&timeoutSeconds=3&fieldSelector=metadata.name%3D")
start = time.time()
end = start + int(sys.argv[2] if len(sys.argv) > 2 else 60)


def connect():
    c = http.client.HTTPSConnection(host, context=tls, timeout=20)
    c.connect()
    return c


def worker(k):
    count = lost = 0
    delay = 0.003
    api = connect()
    while time.time() < end:
        name = f"watch-{int(start)}-{k}-{count}"
        count += 1
        watch = connect()
        opening = threading.Thread(target=watch.request, args=("GET", WATCH + name))
        opening.start()
        time.sleep(random.uniform(0, 2 * delay))
        api.request("POST", PATH, json.dumps({"metadata": {"name": name}}), {"Content-Type": "application/json"})
        made = api.getresponse()
        version = json.loads(made.read())["metadata"].get("resourceVersion")
        assert made.status == 201, made.status
        opening.join()
        got = []
        for line in watch.getresponse():
            event = json.loads(line)
            got.append((event["type"], event["object"]["metadata"].get("resourceVersion"), event["object"].get("message")))
            if event["type"] == "ADDED":
                break
        if not got or got[-1][0] != "ADDED":
            lost += 1
            print("not told of the one made at", version, "but", got, flush=True)
        # Aim at the moment the watch opens, before which the object comes first.
        delay = min(0.02, max(0.0002, delay * (0.97 if len(got) == 1 else 1.03)))
        api.request("DELETE", f"{PATH}/{name}")
        api.getresponse().read()
        watch.close()
    return count, lost


with concurrent.futures.ThreadPoolExecutor(WORKERS) as pool:
    counts, losses = zip(*pool.map(worker, range(WORKERS)))
print(f"{sum(counts)} watches, {sum(losses)} not told")
sys.exit(sum(losses) > 0)
