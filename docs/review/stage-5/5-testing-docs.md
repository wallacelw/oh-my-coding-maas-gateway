# Stage 5 — The testing mechanism + the documentation review (dossier)

Status: **CLOSED — gate approved 2026-12-19** (the pre-merge additions)
Built: 2026-12-18/19 · branch `opencode-v2` @ `1912a07` (dossier) → `79ecbab` + `45bc699` → `51754e9` (validated)
Scope: two parts, both user-directed pre-merge additions:
**(A)** a new `testing/` folder preserving the DinD sandbox mechanism
and its best practices; **(B)** a full documentation review + the
docs/ cleaning (the review-stage artifacts).

## Part A — The testing folder

The 4d matrix built a working, hard-won sandbox mechanism that
currently lives only in `/tmp/opencode/4d-lifecycle.sh` (ephemeral)
and prose in the 4d dossier. It should be a permanent, reusable
asset of the repo.

**[PROPOSE-A1] `testing/` at the repo root** (not scripts/ — it is
not install-pipeline code; AGENTS.md's structure section gains the
row):

```
testing/
  README.md              — the best practices (below)
  sandbox-lifecycle.sh   — the generalized DinD lifecycle
```

**`testing/sandbox-lifecycle.sh`** — the 4d script generalized:
- Parameters: `--from=<ref>` (the release to install first, default
  `origin/main`), `--to=<ref>` (the release to upgrade to, default
  the current checkout), `--tools=<all|litellm>` (scope), `--keep`
  (skip the uninstall stage), `--skip-uninstall` aliases
- The stages preserved: S0 base prereqs → S0b docker pre-start →
  U1 fresh install @from → U2 the upgrade @to (with the .env
  before/after diff, the VK-record count, the plugins probe, the
  full validation with the tools on PATH) → U3 full uninstall →
  the post-state evidence
- The diagnostics-on-failure blocks (the db inspect/healthcheck
  log/postgres logs) retained
- Key masking throughout (the real MaaS key never lands in a log)

**`testing/README.md`** — the best practices, each earned by a real
4d failure:

1. **The DinD pattern**: a privileged `ubuntu:24.04` container with
   `-v <named-volume>:/var/lib/docker` (without it: overlay-on-
   overlay whiteout failures on image extraction) and
   `--cgroupns=host` (without it: the cgroupv2 domain-controllers
   failure). The pipeline's own `prereq_ensure_docker` installs
   Docker inside; the daemon pre-start (`nohup dockerd`) is needed
   for code older than the systemd-less fix (2.5.0+ starts it
   itself).
2. **The disk budget**: ~8GB for the full lifecycle (two complete
   image sets + npm globals + the volume); check/prune before runs.
3. **The stderr lesson**: `log_warn`/`log_error` go to stderr —
   capture `2>&1` INSIDE the container exec, or failure lines bypass
   the log file (a real 4d run nearly lost its only failure
   evidence this way).
4. **The PATH lesson**: assertion execs need the tools' install
   dirs on PATH, or 05's absent-tool auto-skip silently skips the
   tool sections — a vacuous pass (the 4d "141/0/2 passed" that
   validated nothing about the tools).
5. **Diagnostics-on-failure**: capture `docker inspect` (OOM/
   restart/health), the healthcheck attempt log, and the service
   logs BEFORE the trap cleans the container.
6. **Probes pinpoint format changes**: the plugins-entry probe is
   what caught the opencode 2.6.4 string-vs-object format change.
7. **The .env before/after diff**: the upgrade-preservation
   assertion (the var-set delta must be exactly the expected).
8. **When to run**: pre-merge lifecycles (the U1→U2→U3 flow), after
   major pipeline changes, and when a new upstream release changes
   config formats.
9. **The other testing layers**: the selftest harnesses
   (`03a_opencode.sh --selftest`, `update.sh --selftest` — fast, no
   network) and the live validation (`05_validate.sh`) — the
   sandbox lifecycle is the third layer, for the flows that cannot
   run against the live box.

## Part B — The documentation review + the docs/ cleaning

**[PROPOSE-B1] The full documentation review** — all seven docs
(~5,950 lines) against the final 2.5.0 state:

| Doc | Lines | Review focus |
|---|---|---|
| README.md | 146 | The overview: accurate feature list, the install one-liner, the doc map |
| TOOLS.md | 199 | The five-tool comparison: the status line (the verified dates), every claim against 2.5.0 |
| SKILL.md | 358 | The companion: the menu, the options, the recovery table — installed-copy accuracy |
| AGENTS.md | 370 | The dev rules: the structure section (+ testing/), the validation commands, the version policy — accurate for the new layout |
| INSTALLATION.md | 742 | The how: every script's flags/behavior, the pipeline tables, the env-var table |
| REFERENCE.md | 1,274 | The what: the Key Contract, the script table, the endpoints, the bundles model, the lifecycle |
| CHANGELOG.md | 2,859 | Append-only history — verify the 2.5.0 entry's accuracy only |

Review dimensions per doc: **accuracy** (every claim vs the code),
**consistency** (the AGENTS.md cross-file rules, one final sweep),
**staleness** (dates, versions, references to removed things),
**duplication** (each topic documented once, links elsewhere), and
**organization** (section order, navigability).

**[PROPOSE-B2] The docs/review cleaning** — 20 files (plan.md +
19 dossiers, ~everything the effort produced). Options:

- **(a) Keep as-is** — the historical record; plan.md's gate log
  remains the canonical summary. No action.
- **(b) Archive** — move the stage dossiers to
  `docs/review/archive/stage-N/`; plan.md stays at the top with a
  terminal "effort complete, merged at 2.5.0" note and links into
  the archive. The active docs/ tree shrinks to one file.
- **(c) Consolidate** — plan.md's gate log + a new short
  `docs/review/summary.md` (the effort's outcomes: what changed,
  the decisions, the follow-ups); the dossiers archived as in (b).

**Recommendation: (b)** — the dossiers are the evidence record
(referenced by the gate log and worth preserving verbatim), but
they should not sit at the top of the tree as if the effort were
still active. plan.md gets the terminal note. (c)'s summary adds a
second document that must be maintained; the CHANGELOG's 2.5.0
entry already serves that role.

**[PROPOSE-B3] The terminal updates**:
- plan.md: the Terminal section marked complete (the merge gate
  approved at <date>), the status header updated
- The deepwork progress file (local): closed
- TOOLS.md's status line: the final verified date + the 2.5.0 state
- A final cross-file consistency sweep (the AGENTS.md rules) across
  all seven docs + configs/.env.template + .githooks

## Validation plan (after approval)

1. `bash -n testing/sandbox-lifecycle.sh`; a `--help` render.
2. The docs review: each doc read end-to-end against the code;
   every finding fixed; the cross-file sweep clean.
3. The docs/review reorganization (per the chosen option) — all
   internal links still resolve (plan.md → archive paths).
4. The full `05_validate.sh` unchanged (184–185/0).
5. A `testing/sandbox-lifecycle.sh --from=origin/main --to=HEAD
   --tools=litellm` smoke run (the scoped lifecycle, faster than
   the full one) proving the generalized script works from its new
   home.
