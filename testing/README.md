# testing/ — The sandbox lifecycle + best practices

This folder holds the repo's third testing layer: the **DinD sandbox
lifecycle** — the full install → upgrade → uninstall flow inside an
isolated Docker container, for exactly the flows that cannot run
against a live box.

## The three testing layers

| Layer | What | Cost | When |
|---|---|---|---|
| Selftests | `03a_opencode.sh --selftest`, `update.sh --selftest` — fixture tests of intricate logic (the migration jq, the update decision logic) | seconds, no network | after touching that logic |
| Live validation | `./scripts/05_validate.sh` — the 185-check suite against the running stack | ~1 min | after any change |
| The sandbox lifecycle | `testing/sandbox-lifecycle.sh` — fresh install of one release, the upgrade to another over it, the full teardown | ~15–30 min, ~8GB disk | pre-merge, after major pipeline changes, when an upstream release changes config formats |

## Running the lifecycle

```bash
./testing/sandbox-lifecycle.sh                          # main → the current branch, all tools
./testing/sandbox-lifecycle.sh --tools=litellm          # the scoped lifecycle (faster)
./testing/sandbox-lifecycle.sh --keep                   # keep the sandbox up for inspection
```

Logs land in `/tmp/opencode/sandbox-lifecycle/`. The real MaaS key
(from the local `.env`) is used for the sandbox's smoke calls and is
masked in every captured line.

## The best practices (each earned by a real failure)

1. **The container pattern**: a privileged `ubuntu:24.04` container
   with `-v <named-volume>:/var/lib/docker` and `--cgroupns=host`.
   - Without the named volume: the inner Docker's overlay2 sits on
     the outer overlay → **whiteout-conversion failures** on image
     extraction ("failed to convert whiteout file ... operation not
     permitted").
   - Without `--cgroupns=host`: on cgroupv2 hosts the inner runtime
     hits **"cannot enter cgroupv2 ... domain controllers — invalid
     state"** and no container can start.
   - `docker:dind` (Alpine) is not usable for this pipeline — the
     pipeline's prerequisite installs require apt. Plain Ubuntu +
     the pipeline's own `prereq_ensure_docker` (get.docker.com) is
     both more realistic and exercises the pipeline's own path.
2. **The daemon pre-start**: `nohup dockerd` before the pipeline
   runs. Code at 2.5.0+ starts the daemon itself on systemd-less
   boxes (the verify-and-fall-through fix); older code (the
   `--from=` release) cannot — the pre-start models the documented
   "docker already running" prerequisite state for it.
3. **The disk budget**: ~8GB for the full lifecycle (two complete
   image sets + npm globals + the volume). Check `df` and prune
   before runs — a starved volume fails as
   `postgres: could not write lock file "postmaster.pid": No space
   left on device`, which looks like a pipeline bug and is not.
4. **The stderr lesson**: `log_warn`/`log_error` go to **stderr**.
   Capture `2>&1` *inside* the container exec (`XC` in the script),
   or the failure lines bypass the log file entirely — a real run
   nearly lost its only failure evidence this way.
5. **The PATH lesson**: assertion execs need the tools' install dirs
   on PATH (`~/.opencode/bin`, `~/.bun/bin`, `~/.local/bin`,
   `~/.pi/agent/bin`), or 05's absent-tool auto-skip silently skips
   the tool sections — a **vacuous pass** that validates nothing
   about the tools (a real run's "141/0/2 passed" had skipped every
   tool section).
6. **Diagnostics-on-failure**: before the cleanup trap fires,
   capture `docker inspect` (OOM/restart/health state), the
   healthcheck attempt log, and the service logs. The difference
   between "the db is unhealthy" and the actual cause is one
   `docker logs` away — but only if you capture it in time.
7. **Probes pinpoint format changes**: when a check fails after an
   upgrade, probe the actual artifact (the script captures the
   plugins entry + versions). This is how the opencode 2.6.4
   string-vs-object plugin-entry format change was identified.
8. **The .env preservation diff**: capture the .env var set before
   the upgrade and diff after — the delta must be exactly the
   expected additions, nothing lost.
9. **Mask the key everywhere**: the real MaaS key flows through the
   sandbox's environment; `sed` it out of every captured line.

## What the lifecycle has caught (the track record)

The 2026-12-18 pre-merge run (main 1.36.4 → the 2.5.0 branch) found
four real defects, all fixed before the merge:

- `prereq_ensure_docker` could not start the daemon on systemd-less
  systems (no fall-through after a failed `systemctl`)
- the db healthcheck lacked a `start_period` (the upgrade path could
  declare the db unhealthy mid-recovery)
- `01_env.sh` had no `--dry-run` (the only script without one)
- opencode 2.6.4 writes string-shaped plugin entries where ≤2.5.x
  wrote objects — the slim pin check failed on **any fresh install
  at HEAD** until fixed for both shapes
