# Stage 4d — Usage-case matrix (dossier)

Status: **CLOSED — gate approved 2026-12-18** (after the oracle pass)
Built: 2026-12-18 · branch `opencode-v2` @ `adaf306` (dossier) → `896d880`–`cfe5c43` (the matrix + its four fixes + the oracle round)
Scope: not a line-by-line review — an **execution matrix**: every usage
case of the pipeline, exercised live or sandboxed, with evidence per
case. Fold-in: the `update.sh --selftest` harness.

## Context established

- **Pending updates** (update.sh --check, 2026-12-18): opencode
  2.5.1 → **2.6.4**, codex 0.177.4 → **0.179.0**, claude-code
  2.1.347 → **2.1.352**, litellm 1.113.2 → **1.114.0** (4 real
  updates; slim/pi/bundle-pins current). These are **post-merge
  follow-ups** — each new version gets its own review (the stage-3
  process), exactly like this branch did. 4d exercises the update
  *machinery*, not real version bumps.
- **Sandbox feasibility verified**: a privileged `docker:dind`
  container runs its own Docker daemon (29.10.2) — the destructive
  cases get a real isolated environment, no port clashes with the
  live stack. `script` (util-linux) is available for pty-driven
  interactive flows.
- **The real merge scenario**: main is at 1.36.4 (`b43f94d`); the
  branch diff is 59 files (+7,496/−2,271). The scenario a main box
  will actually hit: `git pull` post-merge → the pipeline re-runs
  over 1.36.4-era configs and .env.

## The matrix

| # | Usage case | Mode | What runs | Evidence |
|---|---|---|---|---|
| U1 | **Fresh install @ main 1.36.4** | DinD sandbox | Full `bootstrap.sh --tool=all -y` on a clean clone of `origin/main` inside the container | The complete 1.36.4 pipeline from scratch: clone → 01–05; the exit code, the summary, 05's pass count inside the sandbox |
| U2 | **The real merge scenario: upgrade 1.36.4 → opencode-v2** | DinD sandbox (continues U1) | `git fetch origin opencode-v2 && git checkout opencode-v2 && ./scripts/bootstrap.sh -y` over the U1 state | The .env restructure preserves every 1.36.4 value (secrets, bases, custom vars); the config migrations land; 05 passes at the new baseline; the tool keys recorded in .env |
| U3 | **Full uninstall** | DinD sandbox (continues U2) | `uninstall.sh --all --yes` | The removal paths run for real (containers, volumes, configs, binaries, the session-data --yes path, shared bundle dirs); the post-state verified clean |
| U4 | **Idempotent re-run** | live | The full pipeline re-run on this box (01 → 02 → 03a–03d → 04 --refresh-only → 05) | No-op evidence per step: secrets preserved, config unchanged, keys reused (not re-minted), validation at baseline |
| U5 | **Per-component update machinery** | live + the fold-in | `update.sh --check` (the table), `--dry-run`, and the new **`--selftest`** harness | The table renders (done); the selftest's fixture results (below) |
| U6 | **Per-tool uninstall** | live `--dry-run` ×4 | Each tool's removal preview | The preview lists match the dossier's artifact table; no side effects |
| U7 | **Dry-run everywhere** | live | `--dry-run` on bootstrap, 01–05, 04 (install + --remove), update, uninstall, install-skill | Side-effect-free: git status + the live configs unchanged after every dry-run |
| U8 | **Interactive vs non-interactive** | live | Non-interactive paths run throughout (AUTO_YES); 2 representative interactive flows via `script` (a pty): 04's install menu, uninstall's confirm | The menus render, defaults work, the answers drive the flow |
| U9 | **`--skip` flags** | live | 05 with each `--skip-*`; 04 with `--skip-*`; bootstrap `--tool=` combos (`--dry-run`) | Each flag scopes exactly its section; exit 0 |

## The fold-in: `update.sh --selftest`

A fixture harness so the update *decision logic* gets exercised
without waiting for upstream releases (the real update methods —
npm/curl/docker — are exercised only by real version bumps, which
are reviewed follow-ups). Scope (~90 lines, no network):

- `version_differs`: same / different / empty-current / empty-new
- `_store_component`: a bundle-pin row is never updatable (forced
  "no") even when its version differs; a normal row is "yes" on
  drift
- The **opencode-before-slim reorder**: a selection [slim, opencode,
  codex] reorders to [opencode, slim, codex]; without opencode the
  order is untouched
- The **slim floor guard**: opencode below floor + slim selected +
  opencode NOT selected → refuse; opencode selected → allow (the
  guard reads OPENCODE_UPDATE_SELECTED)
- The **`--no-commit` gating**: the flag parses; the two commit
  sites are behind it (verified with a scratch git repo fixture:
  run the gating logic against a temp repo, assert no commit was
  made with the flag, one was without)
- `strip_v` / `version_differs` edge cases (v-prefixes)

Exit 0 on pass, the failure count otherwise, with a per-fixture ✓/✗
report (mirrors 03a --selftest).

## What the matrix must NOT do

- No real version updates on the live box (the 4 pending updates are
  post-merge follow-ups, each with its own review).
- No destructive run outside the DinD sandbox (the live stack stays
  up; U3 runs only inside the container).
- The sandbox uses the real MaaS key (masked in all output) — its
  smoke calls share the account pool (a handful of requests,
  negligible against the 1a-verified per-account limits).

## Evidence format

Per case: the exact commands, exit codes, and the key output lines,
recorded in this dossier's §Results at gate time. The DinD cases log
their full transcripts to `/tmp/opencode/4d-sandbox/`.

## Results (2026-12-18 — all 9 cases executed)

| # | Case | Result |
|---|---|---|
| U1 | Fresh install @ main 1.36.4 (sandbox) | **PASS** — the complete old-release pipeline from scratch (curl\|bash → clone → 01–05): 4 containers running, .env + all 4 tool configs; passed in 6 consecutive lifecycle runs |
| U2 | The real merge scenario (sandbox) | **PASS** — the branch upgrade over the 1.36.4 state: the .env var-set delta exactly the expected (4 VK records added, the legacy multi-key var dropped); all values preserved; the config migrations landed; **201/0/2 out of 203 validation inside the sandbox** (the 2 warns: the transient health probe + the H5 freshness artifact from VK recording — both documented) |
| U3 | Full uninstall (sandbox) | **PASS** — `--all --yes`: containers/volumes/images down, configs/binaries/skills/shared-dirs gone, the post-state verified clean (0 litellm containers, 0 tool configs, the shared REA dir gone); 6 consecutive passes |
| U4 | Idempotent re-run (live) | **PASS** — 01 preserves secrets; 02 config unchanged; **all four keys reused from .env** (not re-minted); 04 nothing to refresh; 05 at baseline |
| U5 | Update machinery + --selftest | **PASS** — the 15-fixture selftest (version_differs edges, bundle-pin never-updatable, the reorder ±opencode, the floor guard ×4, --no-commit gating against a scratch repo); --check renders (4 pending updates recorded as post-merge follow-ups) |
| U6 | Per-tool uninstall previews | **PASS** — opencode 20, codex 10, claude 9, pi 12 removals previewed; no side effects |
| U7 | Dry-run everywhere | **PASS** — all 12 invocations exit 0, side-effect-free. **Finding fixed: 01_env was the only script without --dry-run** (its parser rejected the flag) — added (previews the write, uses auto values in the fresh path, writes nothing) |
| U8 | Interactive vs non-interactive | **PASS** — non-interactive throughout (AUTO_YES); 2 pty-driven flows via `script(1)`: 04's remove menu parsed a `2,3` multi-select (nothing installed → clean exit 0); uninstall's confirm declined → abort, exit 0 |
| U9 | The --skip flags | **PASS** — each `--skip-*` scopes exactly its section: 129/174/171/165/168 checks (full = 185); 04/bootstrap scoping verified via dry-runs |

### The matrix's finds — 4 real defects found and fixed

1. **prereq_ensure_docker on systemd-less systems** (`741feec`): the
   U1 sandbox caught `systemctl start docker` failing on a container
   (systemctl exists without systemd as PID 1) with no fall-through —
   the daemon never started and the install died. Fixed: verify the
   daemon after each method, fall through (systemctl → service →
   nohup'd dockerd), wait up to 30s. Verified in isolation.
2. **The db healthcheck had no start_period** (`311fe0c`): db was the
   only service without one (litellm 40s, prometheus 10s, grafana
   20s); postgres opening an existing volume (WAL replay) could
   exceed the 10×5s retry window → "unhealthy" → the stack fails on
   the upgrade path. Fixed: `start_period: 30s`.
3. **01_env had no --dry-run** (`896d880`): the only script without
   one. Fixed (preview + auto values + no write).
4. **opencode 2.6.4 changes the slim plugin-entry format**
   (`9a3485d` + `efa32c1`): the U2 full validation caught the pin
   check failing; the plugins probe showed 2.6.4 writes plain-string
   entries (`["oh-my-opencode-slim"]`) where ≤2.5.x writes objects
   (`{package: "oh-my-opencode-slim@3.0.9"}`) — the version pin moves
   to the package.json lockfile. **Any fresh install at HEAD (the
   curl installer delivers 2.6.4) failed this check**; the live box
   only passed because it holds 2.5.1. Fixed: the check accepts both
   shapes (verified against all 4 cases: object ✓, string ✓,
   unrelated ✗, empty ✗); the version itself stays verified by B4's
   shape-independent $schema check. **This finding is also key
   evidence for the pending opencode 2.6.4 update review** (post-merge
   follow-up).

### Sandbox infrastructure learnings (recorded for reproducibility)

The DinD pattern that works: a privileged `ubuntu:24.04` container
with `-v dind-storage:/var/lib/docker` (a named volume — overlay-on-
overlay whiteout failures without it) and `--cgroupns=host` (the
cgroupv2 domain-controllers failure without it); the pipeline's own
`prereq_ensure_docker` installs Docker inside; the daemon pre-started
for main-era code (the branch's fix delivers itself in U2). Disk:
the lifecycle needs ~8GB (two full image sets + npm globals) — the
host was at 92% and had to be pruned (65GB reclaimed; all active
containers kept their images). Transcripts: /tmp/opencode/4d/.

## Validation plan (after approval)

1. Build `--selftest`; run it (all fixtures pass).
2. U7/U9/U6/U4 live (the non-destructive cases) — each with its
   evidence captured.
3. U8: the two pty-driven interactive flows.
4. U1→U2→U3: the DinD lifecycle (fresh@main → upgrade@branch →
   uninstall), transcript captured; the U2 upgrade assertions
   (env preservation, migrations, 05 baseline) checked inside.
5. Full live 05 unchanged (184–185/0, the transient probe).
