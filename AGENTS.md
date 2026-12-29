# Working on bloody-k8s

- Learn Blood from `~/.blood/toolchains/v0.0.26/share/skill/SKILL.md` first.
- The goal is the lightest Kubernetes. Measure memory, CPU and disk with
  `scripts/idle.sh` before and after a change that could move them.
- Decisions go in `plan/`, which has no `needs`, with a test beside them.
  `guest/` and `app/` only carry them out.
- `blood check` and `blood test` while you work; `scripts/test.sh` before you
  commit. It uses its own state directory and kubeconfig.
- Anything the guest starts before `/dev` is mounted fails: a child process
  needs `/dev/null`.
- `std.sys.argv_command` drops stdout unless you set `.stdout = .Capture`.
- PID 1 has 50 ms of timer slack, so bound its waits by time, not by count.
- A version of Kubernetes is a directory of `kube/`, and a word in `VERSIONS` of
  `plan/cluster.blood`, the newest first. To add one, copy the nearest: put the commit,
  the SHA-256 of its source archive, its Go and its date in `source`, bring
  `kubernetes.patch` over by hand, and let `compat.go` hold what the Go files beside it
  can't share. Then run `scripts/test.sh`, and the conformance tests of that version.
  Keep the versions few: each needs all of this again after a change to `kube/`.
- `FIRST_VERSION` is what clusters run that were made before they noted a version.
