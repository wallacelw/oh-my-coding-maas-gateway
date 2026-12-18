# Stage 4d — Usage-case matrix (dossier)

Status: **FOR REVIEW** — gate 4d
Built: 2026-12-18 · branch `opencode-v2` @ `a53b99e` (VERSION 2.4.0)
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

Exit 0/1 with a per-fixture ✓/✗ report (mirrors 03a --selftest).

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

## Validation plan (after approval)

1. Build `--selftest`; run it (all fixtures pass).
2. U7/U9/U6/U4 live (the non-destructive cases) — each with its
   evidence captured.
3. U8: the two pty-driven interactive flows.
4. U1→U2→U3: the DinD lifecycle (fresh@main → upgrade@branch →
   uninstall), transcript captured; the U2 upgrade assertions
   (env preservation, migrations, 05 baseline) checked inside.
5. Full live 05 unchanged (184–185/0, the transient probe).
