# Stage 4b — Numbered scripts line-by-line review (dossier)

Status: **CLOSED — gate approved 2026-12-18** (after the oracle + council passes)
Built: 2026-12-18 · branch `opencode-v2` @ `5c7e411` (dossier) → `79ea2ff` (implementation) → `3d692d6` (council fixes)
Scope: `scripts/01–07` + `03a–03d` (4,816 lines, all read line-by-line) +
the nine accumulated fold-ins from the plan + **the user adjustments:
remove 07, remove 06, restructure .env** (decisions 2026-12-18: remove
entirely ×2; keys in .env).

## Evidence base

- **Static**: `bash -n` clean on all 10 scripts (4a's run; re-verified
  after the fold-in).
- **Live (2026-12-18)**: the 3 baseline warnings identified exactly
  (transient health-probe · drawio-absent · rea-engines-BYO); the
  `stat -c` sites mapped (5 across 02/03a/03c/05); uninstall.sh's
  existing `--bundles --tool=` removal path read (the 04-rework
  context); every hand-maintained check count re-counted by hand
  (B3 11/13, B4 28, D3 5, E3 8, F3 4 — all currently correct).

## Fold-in map (plan → this dossier)

| Plan fold-in | Section | Proposal |
|---|---|---|
| 04 per-tool install/uninstall rework | §7 | P5 (+Q1 menu defaults) |
| Validator skip semantics | §8 | P11 (+Q2 warn vs note) |
| Check-count bookkeeping | §8 | P12 |
| claude-* passthrough drift check | §8 | P8 |
| Bundle-absent gates rework | §8 | P10 |
| pi declaration asserts | §8 | P9 |
| Kill `grep -A 20` distance checks | §8 | P7 |
| migration-jq unit test | §3 | P3 |
| 02 `stat -c` vs shared helper | §2/§8 | P13 |

## 1. 01_env.sh (388 lines) — [KEEP] core + 1 proposal

- **[KEEP]** The whole secrets flow: per-secret preserve-or-regenerate
  (the DB_PASSWORD volume guard is excellent — both the missing-var
  road and the --force road), the embedded-quote guard (173–187), the
  unknown-vars preservation grep (documented shuffle-avoidance), the
  trap hygiene, the validation block.
- **[PROPOSE-1]** Line 248's error says *"Use --api-key=KEY or set
  HUAWEI_MAAS_API_KEY env var"* — **`--api-key` does not exist** (01
  parses only `--force`). Fix the message to match reality.

## 2. 02_litellm.sh (562 lines) — [KEEP] core + 2 proposals

- **[KEEP]** Config generation (the emit_deployment shape — verified
  across stages 1–3), compare-before-write with the mtime-touch
  rationale, the port-conflict triage (ours/stale/foreign), the
  health-wait with DB-auth and crash-loop fast-fail, the restart-only-
  if-changed logic.
- **[PROPOSE-13 — the `stat -c` fold-in]** Line 406 uses raw
  `stat -c '%a'`; 05 has the portable `file_perms` helper (Linux
  `stat -c` / BSD `stat -f`). Promote `file_perms` to common.sh and
  use it at all five sites (02:406, 03a:284+338, 03c:186, 05 internal).
  Note: 02 checks for **644** (config.yaml is deliberately readable by
  the container UID) — the helper returns the mode; comparisons stay
  at call sites. 05:386–387's `stat -c '%Y'` (mtime) is a different
  flag — out of scope, noted.
- **[KEEP]** The passthrough emission (supported_endpoints +
  cache_control_ttl, lines 250–251) — the P8 drift check verifies
  exactly these.

## 3. 03a_opencode.sh (356 lines) — [KEEP] core + 1 proposal

- **[KEEP]** Version-floor install logic, the bashrc legacy cleanup,
  key reuse with live validation, the merge-preserve of external
  registrations, the unchanged-path perm enforcement (284, 338).
- **[PROPOSE-3 — the migration-jq unit test]** The v1→v2 MCP migration
  jq (249–261: legacy `.mcp` entries with `enabled` → `.mcp.servers`
  with `disabled`) is the most intricate transform in the repo and has
  zero coverage — it only runs against a real legacy config, which no
  longer exists anywhere. Proposal: extract it into a function
  (`migrate_legacy_mcp_servers <json>`) and add a `--selftest` mode
  with fixtures: (a) v1 config with enabled/disabled entries → correct
  disabled mapping, (b) v2 config → preserved untouched, (c) mixed →
  v2 wins over legacy, (d) the merge jq (266–272) round-trip.
  Assertions via `jq -e`; exit 0/1. ~50 lines total.

## 4. 03b_codex.sh (220 lines) — [KEEP] core + 1 proposal

- **[KEEP]** The MCP-block preservation awk (byte-stable with
  mcp_register_codex's forms), the catalog cmp-before-copy, key reuse.
- **[PROPOSE-14]** 03b's unchanged paths (config.toml 184–185, .env
  204–205) skip the write **without enforcing 600** — 03a and 03c both
  fix permissions on unchanged content ("external tools may relax
  it"). 03d has the same gap (models.json 317–318, settings.json
  343–344). Add the perm-fix-on-unchanged to 03b and 03d for
  consistency (4 sites, ~4 lines each).

## 5. 03c_claude_code.sh (251 lines) — [KEEP] everything

- **[KEEP]** The settings block (anchors, allowlist,
  replaceBuiltInOptions — user-TUI-verified in 3c), the --slurpfile
  merge with the arg-limit rationale, the del() cleanups for retired
  keys, the VSCode extension handling. The `stat -c` at 186 folds into
  P13. No other changes.

## 6. 03d_pi.sh (363 lines) — [KEEP] everything

- **[KEEP]** The npm-primary + pi.dev-fallback install (the
  never-auto-start discipline: setsid/tee tricks, documented), the
  models.json generator (input/reasoning/cost declarations — 3d-
  verified), the settings.json merge (defaultModel +
  defaultThinkingLevel high), the version-drift surfacing (03d
  installs, update.sh owns updates). P14 covers the perm-on-unchanged
  gap. No other changes.

## 7. 04_skills_mcps.sh (691 lines) — THE REWORK (P5) + 2 proposals

- **[KEEP]** The install machinery: per-bundle runners with
  version-pin gating, the REA re-registration-on-version-change rule,
  the drawio entry-existence gate, refresh-only mode, the exit-code
  contract (0/1/3), the interactive menu's flag-locked components.
- **[PROPOSE-16]** The header (lines 10–15) says *"optional-but-
  default-on"* and marks all three bundles *"default on"* — **stale
  since lean-all** (2026-12-16): no bundle is default-on; 04 is the
  opt-in installer. Fix the header.
- **[PROPOSE-5 — the per-tool uninstall rework, user directive
  2026-12-15]** 04 installs; removal lives only in uninstall.sh
  (`--bundles --tool=`, lines 119–156 — whole-stack teardown context).
  The directive: the script that adds bundles must also remove them,
  per tool. Proposal — a `--remove` mode on 04:
  - `04_skills_mcps.sh --remove [--skill] [--rea] [--drawio]
    [--tool=opencode,codex]` (default: all detected tools; `--tool=`
    filters — same granularity as install's `--skip-*`)
  - Removal per tool: companion → `skill_uninstall_$tool`; REA →
    `mcp_unregister_$tool rea` + `bundle_uninstall_one
    reverse-engineer-anything` + shared-dir cleanup
    (`~/.agents/skills/reverse-engineer-anything` removed only when NO
    tool still registers REA); drawio → `mcp_unregister_$tool drawio`
    + `bundle_uninstall_one drawio` — **all helpers already exist**
    (skills.sh/mcp.sh); 04 gains only the mode + plumbing.
  - npm globals (rea-agents, @drawio/mcp) are NOT removed by default —
    they're shared across tools; a `--purge` flag adds them (+
    `rea uninstall`) for the last-tool-out case.
  - Interactive: a remove menu mirroring the install menu;
    `--remove --yes` for non-interactive.
  - uninstall.sh's `--bundles` stays (whole-stack teardown also does
    the npm uninstalls); the boundary gets documented: **04 = bundle
    lifecycle (install/refresh/remove per tool); uninstall.sh =
    whole-stack teardown**.
- **[QUESTION-1]** The interactive menu pre-selects all three bundles
  (`[1,2,3]` default). Under lean-all, is running 04 itself the
  opt-in (keep all-3 default — my recommendation: the explicit run +
  scope display + confirm is the consent), or should the default be
  companion-only (`[1]`, REA/drawio opt-in per session)?

## 8. 05_validate.sh (1,629 lines) — the six fold-ins + 2 proposals

- **[KEEP]** The section architecture (A–H), the moderation-aware
  health analysis, the pricing-drift detector (container cost map),
  the M6 auth'd-catalog lesson comment, G's key-isolation design, H's
  per-tool-optional semantics (H2/H3/H4/H7), the H1
  registration-baked-node extraction, the H7 PATH-judging rationale.

### P7 — kill the `grep -A 20` distance checks (lines 520, 541)

Both off-peak checks use `grep -A 20 "model_name: \\(claude-\\)\\?$model"`
— a fixed 20-line window. A deployment block that grows past 20 lines
(more model_info fields) silently reads into the next block or misses
the field. **Proposal**: a block-scoped helper — extract from the
`- model_name: <name>` line to the next `- model_name:` (or EOF), then
count fields within the block:

```
deployment_block <config> <model_name>   # prints the block
```

Both off-peak checks (and P8's new checks) use it. Alternative
(considered, not recommended): 02 emits a JSON sidecar manifest — a
second artifact that can itself drift; the config stays the source of
truth. The BRE `\\(claude-\\)\\?` awkwardness disappears with exact
block-header matching.

### P8 — claude-* passthrough drift check (fold-in 2026-12-16)

Nothing in section A verifies the keys that enable Claude Code prompt
caching — a silent regression (02 regenerated without them) restores
full-price billing (~5× warm-request cost). **Proposal**: for each
model, the `claude-<model>` deployment block (via P7's helper) must
contain `supported_endpoints:` including `/v1/messages` AND
`cache_control_ttl: true` — 2 new checks per model (4 total at
MODEL_COUNT=2), fail with the re-run-02 remediation.

### P9 — pi declaration asserts (from 3d)

F3 checks wiring only; a stale models.json/settings.json (catalog
changed, 03d not re-run) passes today. **Proposal** (~6 checks):
per-model `input` matches VISION membership (deepseek
`["text","image"]`, glm `["text"]`), `reasoning` matches REASONING
membership, `cost` present with input/output/cacheRead (cacheWrite 0);
settings.json `defaultModel` is a catalog model and
`defaultThinkingLevel == "high"`.

### P10 — bundle-absent gates rework (fold-in 2026-12-17)

H2/H3's absent-bundle warns fire on **every run for the normal lean
state** (2 of the 3 baseline warnings). **Proposal**: absent →
pass-with-note, matching H4's companion pattern —
`pass "REA bundle not installed (optional — install via
04_skills_mcps.sh)"`. Same for H7's engines warn (its own text says
"normal — bring your own"; a warn that says normal is a note). New
baseline: **169/0/1** (the genuinely-transient health probe) — or
170/0/0 when the probe is clean.

### P11 — validator skip semantics (user-raised 2026-12-12)

Absent tool binaries FAIL today (B1/D1/E1/F1 + their config checks)
unless `--skip-*` is passed — wrong for a deliberate partial stack.
**Proposal**: auto-detect — absent binary → the whole section is
skipped with a dim note (not counted), exit code reflects what's
installed; `--skip-*` flags keep working (same path, explicit).
**[QUESTION-2]**: your 2026-12-12 phrasing was "warn+skip" — but a
deliberate absence warning on every run is the same noise problem P10
removes. Recommend **note+skip** (lean-all philosophy: deliberate
absence = normal state); warn would keep the visibility at the cost
of a permanent warning. Which?

### P12 — check-count bookkeeping

The absent-config counts are hand-maintained constants: B3
`SKIP_N=11/13`, B4 `fail_n 28`, D3 `fail_n 5`, E3 `fail_n 8`, F3
`fail_n 4` (all re-verified correct today — but each is one
forgot-to-bump away from drift). **Proposal**: derive them — each
section's check list becomes a `CHECKS=(desc expr desc expr ...)`
array; present-config → `check_jq` over it; absent-config → the count
comes from the array's own length (`$(( $# / 2 ))`). The B4 case (25
pairs + 3 non-jq checks) keeps its 3 as named additions. This makes
the bookkeeping structural. Moderate refactor of B3/B4/D3/E3/F3.

### P13 — file_perms promotion (see §2)

05:129's helper moves to common.sh; 05 keeps using it.

### Also noted (no change)

- C4's hardcoded 43-panel count is a deliberate exact-count gate
  (bump-with-dashboard documented in the 2b dossier).
- A3's health warn is genuinely transient (background probes vs
  moderation) — stays a warn.
- B5's auth'd-fetch comment (the 401-clobber trap) — keep.

## 9. 06_backup.sh (174 lines) — **REMOVED per user decision** (P18)

Reviewed line-by-line before the decision (clean code: the dump sanity
check, 600/700 perms, the ON_ERROR_STOP restore with the EXIT-trap
restart guarantee, the 10#-base prune). **Removed for leanness**:
the only irreplaceable content is the virtual keys (re-mint in
seconds via a 03x re-run) — spend history is already 30d-bounded by
design (`maximum_spend_logs_retention_period: 30d`, the 1d review),
and the admin account re-creates via `/user/update`. The DB is
reproducible state. P19 (keys in .env) further reduces the loss
surface: keys survive DB loss in the .env record.

**[PROPOSE-18]** Remove `scripts/06_backup.sh` + every reference:
- `update.sh:262` — the postgres-major-upgrade status line ("use
  06_backup.sh restore procedure") → reword to the manual path
- README:125–127, INSTALLATION:55+68+279, REFERENCE:126+1115+1123–1143
- SKILL.md:61 + 365 (the 4c SKILL review handles the content)
- AGENTS.md:351 (structure line: "numbered steps 01-07" → "01-05")
- Docs gain a manual preserve-before-reset one-liner:
  `docker compose exec -T db pg_dump -U llmproxy litellm > dump.sql`

## 10. 07_dashboard_shots.sh (182 lines) — **REMOVED per user decision** (P17)

Reviewed line-by-line before the decision (clean code: the capability
dry-run, fail-with-fix normal mode, env-only password passing).
**Removed**: dashboard validation is done by the user directly in
Grafana — the Playwright capture pipeline is unused machinery.

**[PROPOSE-17]** Remove `scripts/07_dashboard_shots.sh` +
`scripts/helpers/grafana_shots.py` + every reference:
- 05's C4 playwright-availability check (1007–1011) — it only
  advertises 07; the C4 section keeps its reachability/dashboard/
  datasource/panel checks
- INSTALLATION:56+68+75+293, REFERENCE:24 (the GRAFANA_ADMIN_PASSWORD
  consumers row drops 07)+127+137+584
- SKILL.md:62 + the "Visual dashboard verification" section (285–292)
- AGENTS.md:351 (with P18)
- The 2b/2c dossiers' historical usage stays (docs/review is archival)

## 11. The .env restructure (P19 — user directive 2026-12-18)

**Goal**: one organized credential record — every login and secret for
every component in a single structured file. Current state: sections
exist but the tool keys are explicitly excluded (a note points at the
tool configs), and there is no unified "who holds what" view.

**[PROPOSE-19]** The new structure (`.env.template` + `01_env.sh`):

```
# ══ LiteLLM Gateway ══     LITELLM_MASTER_KEY, LITELLM_SALT_KEY,
#                           LITELLM_UI_USERNAME, LITELLM_UI_PASSWORD
# ══ PostgreSQL ══          DB_PASSWORD
# ══ Grafana ══             GRAFANA_ADMIN_PASSWORD
# ══ Prometheus ══           PROMETHEUS_RETENTION
# ══ Huawei MaaS ══         HUAWEI_MAAS_API_KEY + both endpoint bases
# ══ Coding Tools ══        OPENCODE_VIRTUAL_KEY, CODEX_VIRTUAL_KEY,
#                           CLAUDE_CODE_VIRTUAL_KEY, PI_VIRTUAL_KEY
# ══ Network ══             BIND_ADDRESS
```

- **Keys in .env** (user decision): the four virtual keys live in
  .env. 03a–03d write them after minting (a small `update_env_var`
  helper in keys.sh: replace-or-append `VAR="value"`, preserving
  everything else, 600 enforced); the reuse chain becomes **.env
  first → tool config fallback (backward compat) → mint**.
- `01_env.sh`: the four vars join the preserve list + the heredoc
  (empty-string defaults in the template; preserved from an existing
  .env like the UI credentials; the unknown-vars grep excludes them).
  01 never generates them — 03x owns minting.
- 05 gains a consistency check per installed tool: the .env key
  matches the tool config key (4 checks; catches a stale .env record
  after a re-mint). The per-tool sections assert their .env var is
  set (only when the tool is installed — composes with P11).
- `docker-compose.yml` is untouched (env_file ignores unused vars).
- REFERENCE's Key Contract table gains the four rows.

## Proposed changes — summary

| # | File(s) | Change | Size / risk |
|---|---|---|---|
| P1 | 01 | fix the stale `--api-key=KEY` message | doc |
| P3 | 03a | migration-jq extraction + `--selftest` fixtures | ~50 lines, low |
| P5 | 04 | **the rework**: `--remove` mode (per-tool, --purge for globals) | ~120 lines, medium |
| P7 | 05 | block-scoped `deployment_block` replaces `grep -A 20` | low |
| P8 | 05 | claude-* passthrough drift checks (4) | low |
| P9 | 05 | pi declaration asserts (~6) | low |
| P10 | 05 | H2/H3/H7 absent → pass-with-note | low |
| P11 | 05 | auto-skip absent-tool sections (note+skip — Q2 resolved) | medium |
| P12 | 05 | derived check counts (CHECKS arrays) | medium |
| P13 | common+02+03a+03c+05 | `file_perms` promotion, 5 sites | low |
| P14 | 03b+03d | perm-fix-on-unchanged (4 sites) | low |
| P16 | 04 | header: lean-all wording | doc |
| P17 | 07+05+docs | **remove 07_dashboard_shots + grafana_shots.py + refs** | removal, low risk |
| P18 | 06+update+docs | **remove 06_backup + refs + manual pg_dump one-liner** | removal, low risk |
| P19 | .env.template+01+03a-d+05+REFERENCE | **the .env restructure — keys in .env** | medium |

**Resolved questions** (user decisions 2026-12-18): Q1 menu default =
keep all-3 (explicit run = opt-in) · Q2 = note+skip · 06/07 = remove
entirely · .env = keys in .env.

## 12. The council review (2026-12-18 — pre-gate, user-requested)

Three seats (alpha: removals + .env record; beta: the 04 --remove mode;
gamma: the 05 hardening) + synthesis. **Unanimous: no HIGH findings;
the stage is sound to close once the fix-now set lands.** All
fix-now items were implemented and re-validated before the gate:

- **M1 (beta)**: the `mcp_unregister_*` helpers always return 0 by
  contract — the remove mode's failure branches were dead code and a
  corrupt config would silently no-op with a success message. Fixed:
  post-unregister re-verification (mirroring install's post-write
  verify); still-present now counts as a failure.
- **M2 (alpha)**: INSTALLATION's restore one-liner was missing
  `-v ON_ERROR_STOP=1` — a regression of the documented 1.18.0
  false-success fix. Fixed (REFERENCE already had it).
- **M3 (alpha)**: `--virtual-key=` was the one unvalidated write into
  the credential record. Fixed per the user decision: an `sk-` format
  check at input time in all four 03x (the live probe is a documented
  follow-up; the B5 smoke test still catches a bad key end-to-end).
- **M4 (gamma)**: the check-count claim mixed pass and total counts.
  Empirically reconciled via a same-state comparison (the old 05 from
  commit 5c7e411 vs the new 05, both against the identical live
  stack): **169 → 185 total = +16 = +17 new checks (4 P8 passthrough
  + 8 P9 declarations + 5 P19 records/G3) − 1 removed (the playwright
  availability check)**; P10's 2 warn→pass conversions do not change
  the total. The historical 170 baseline was measured at a slightly
  different live state; the same-state comparison is authoritative.
- **M5 (beta)**: REFERENCE's Bundle lifecycle now documents the
  `04 --remove` granular path (and the boundary: uninstall `--bundles`
  = both bundles per tool; 04 `--remove` = per-bundle selective);
  INSTALLATION's inline 04 flag list now carries the new flags.
- **LM1 (gamma)**: F3's absent-path message now counts the per-model
  declaration checks it also skips (derived: pairs + 3 × MODEL_COUNT).
- **F1–F9**: the stale `__pycache__` .pyc deleted; the orphaned
  `backups/` .gitignore entry dropped; INSTALLATION's `--repo` row
  repointed to `dump.sql`; update.sh's dump hint aligned
  (`--clean --if-exists`); REFERENCE's restore sequence gained the
  wait-for-healthy note + the bring-stack-back step; D3 converted to a
  CHECKS array (completing P12's coverage); the `--purge` scope line
  now warns when no bundle is selected; the absent skill-dir arms
  print their state; the empty `~/.agents/skills` parent is rmdir'd.

**Deferred as known (D1–D10, no gate block)**: the dead mint-failure
branch under `set -e` (mint's own stderr fires); `update_env_var`'s
non-atomic cross-device `mv`; proxy-down conflated with invalid-key
(pre-existing); the transitional upgrade-path record warns (self-
healing via 03x re-runs); hand-edit edges (spaced vars, template
comment shuffle); G1/G3 reading all on-disk configs regardless of
section scoping (pre-existing); `deployment_block`'s comment-banner
slurp + dot-only escaping + block-scope `/v1/messages` co-occurrence
(harmless against the current emitter); install-side flags silently
ignored in remove mode; the `.bak.*` residue asymmetry vs
uninstall `--bundles`; uninstall.sh's pre-existing shared-dir orphan
when the `rea` binary is gone.

**Verification gaps closed by the orchestrator**: gamma had no shell
(bash -n + --dry-run + the full run were run by the orchestrator:
clean, 184/0/1 observed); beta's static review of M1 was confirmed by
the live round-trip (install drawio→pi, remove, verified clean).

**Remaining scope note**: bootstrap/update/uninstall/install-skill +
the SKILL.md companion review = **4c** (the next dossier); the
usage-case matrix = 4d.

## Validation plan (after approval)

1. `bash -n` all touched scripts; `03a --selftest` passes its fixtures.
2. Full `./scripts/05_validate.sh` — expected new baseline: P10 removes
   2 permanent warns; P8 adds 4 checks, P9 ~6, P19 ~8 (4 consistency +
   4 per-tool .env presence); the exact count reported and recorded as
   the new bookkeeping baseline.
3. P5 live round-trip: `04 --remove --drawio --tool=pi --yes` on a
   throwaway registration (install drawio for pi via 04, remove it,
   verify mcp.json clean + skill dir gone), then re-install to restore.
4. P7/P8 verified against the live config (all 4 passthrough checks
   pass; off-peak checks still pass via block-scoping).
5. P11 spot-check: a PATH-shadowed (simulated absent) tool → section
   skipped with note, exit 0.
6. P17/P18: no orphan references (`grep -rn "06_backup\|07_dashboard\|
   grafana_shots"` → only docs/review historical hits); the manual
   pg_dump one-liner present in the recovery docs.
7. P19 live: re-run 03a → the minted/reused key lands in .env; a
   second run reuses from .env (log line proves the source); 05's
   consistency checks pass.
8. Docs sync: INSTALLATION/REFERENCE/SKILL rows for the removals, the
   04 --remove mode, the .env structure, the new validator semantics.
