#!/bin/sh
# What an idle cluster costs: the VMM's memory footprint, its share of one
# core over SECONDS, and the disk the cluster holds.
#   scripts/idle.sh NAME [SECONDS]
set -eu
dir=${BLOOD_K8S_HOME:-$HOME/.blood-k8s}/clusters/$1
pid=$(pgrep -f "bend-vmm .*$dir/ctl.sock")
cpu() { ps -o time= -p "$pid" | awk -F: '{ print $1 * 60 + $2 }'; }
seconds=${2:-60}
a=$(cpu); sleep "$seconds"; b=$(cpu)
echo "memory: $(footprint -p "$pid" | awk '/Footprint:/ { print $(NF-4), $(NF-3); exit }')"
echo "cpu: $(echo "scale=4; ($b - $a) * 100 / $seconds" | bc)% of a core over $seconds s"
echo "disk: $(du -sm "$dir" | cut -f1) MiB"
