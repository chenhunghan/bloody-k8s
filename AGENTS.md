# Working on bloody-k8s

- Learn Blood from `~/.blood/toolchains/v0.0.25/share/skill/SKILL.md` first.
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
