# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.7.1] - 2026-12-29

### Docs catch up to the current stack — the parallel-tool-calls verification lands, and the companion skill's stale catalog format is fixed

The user's docs review: make the documentation and the companion
SKILL.md reflect the current stack so the skill can explain how to use
it. Three things landed:

- **SKILL.md gains an "Agent Parallelism" section** — the capability
  verified in the 2.7.0-era review: opencode executes every tool call
  from a single model response concurrently (plugin agents included —
  fixer, explorer, council seats), and the slim plugin's subagents run
  concurrently on top. The verified numbers are cited exactly (three
  sleep-3 commands in one assistant message: starts within 0.3s,
  completions within 11ms — ~3s wall, not 9s serial; glm batches
  all-at-once, deepseek often 2+1 — model-chosen batching, concurrent
  execution either way), plus the parallelToolCalls native option for
  the disable case.
- **SKILL.md's Model Management was stale** — it still documented the
  pre-2.7.0 OFF_PEAK_PRICING format (name|hours|costs); now it
  describes the JSON-object format (hours_utc or windows +
  weekday_timezone) and COST_MAP_PENDING_MODELS, and the add-a-model
  procedure gained the pending-cost-map step (with the container-side
  check command).
- **TOOLS.md's opencode section gains the "Parallel tool calls" row** —
  alongside the cache-hit verification, same evidence, same numbers.

Self-review caught one error before it shipped: the first draft cited
"completions within 3ms" — the session record says 11ms (9591/9599/
9602); both files carry the corrected number. The installed companion
skill was refreshed into all four agents (04 --refresh-only). Doc-only
change — the oracle pass is skipped per the doc-only rule; the
verification here is the claims-vs-session-record check above.

## [2.7.0] - 2026-12-28

### deepseek-v4.1-flash-1017 → deepseek-v4.1-flash-1214 — the fast model swaps, with the new workday off-peak schedule

The user's review directive: replace the old 1017 with 1214 across the
stack and the GitHub install path. Verified before touching anything:
both models probe OK on MaaS (both still served); the official model
list (updated 2026-12-22) shows them sharing one row — identical
capabilities (deep thinking toggleable, function calling, prefix
caching, prefix completion, image understanding) and limits (1M/1M/
384K/96K, TPM 2M, RPM 100); the price sheet (updated 2026-12-28) shows
identical rates (peak 0.3/1.2/0.006 USD per M tokens, cache-read 6e-9;
off-peak exactly 50%). What DID change: the off-peak schedule — 1017's
nightly 21:00–08:00 window became a workday schedule (peak = workdays
09:00–12:00 + 14:00–18:00 Beijing; off-peak = everything else +
weekends, and Chinese public holidays upstream — inexpressible in
LiteLLM's weekday schema, matching upstream's own cost-map encoding).

- **The LiteLLM dependency**: the huawei_maas/deepseek-v4.1-flash-1214
  cost-map row exists on LiteLLM main but in NO release (verified absent
  from 1.115.0 and 1.115.1) — while 1.115.0 already supports the newer
  windows off-peak schema (weekday_timezone + windows with weekdays,
  verified in the container's OffPeakPricing type). New
  COST_MAP_PENDING_MODELS (models.sh): pending models get a full
  model_info on their OpenAI-format deployment too (normally the cost
  map supplies it); the removal condition is documented (the litellm
  bump whose release carries the row).
- **The off-peak catalog format**: OFF_PEAK_PRICING entries became
  name|<complete off_peak_pricing JSON object> — emitted verbatim as a
  YAML flow mapping, validated by validate_catalog (JSON parseability +
  required keys), compared whole-object by the drift check (schedule
  keys exact, rate keys float-tolerant — handles both the simple
  hours_utc and the windows forms).
- **The catalog predicates moved to models.sh** (get_off_peak_pricing,
  supports_reasoning/vision/assistant_prefill, is_cost_map_pending) —
  shared by 02's emission and 05's checks, single-sourced.
- **05's checks**: every model_info-derived count now adds the pending
  side (manual blocks, off-peak blocks, capability flags,
  reasoning/vision true+false); the per-model off-peak presence check
  also asserts the pending model's OpenAI block; the pricing-drift
  check gained the pending path — the emitted model_info in the live
  config vs the catalog (the emission is these models' only pricing
  source) — while the cost-map path compares off-peak whole-object.
- **The rename**: 16 files, ~90 occurrences — the 03x probe curls and
  preset assignments, 05's jq assertions and smoke models, the
  opencode/slim templates, the codex catalog + config template, the
  claude anchors (modelOverrides, modelPicker, haiku env routing), the
  grafana dashboard (26), and the five docs. The off-peak schedule
  descriptions rewritten in SKILL.md, REFERENCE.md, and the Spend rate
  panel.

Live proof: 02 regenerated + restarted (healthy in 20s); both formats
smoked through the gateway (thinking + "OK"); the spend rows bill the
new model at the OFF-PEAK workday rates live — 32 in / 19 out →
$1.62e-05 = 32×1.5e-7 + 19×6e-7 exactly (peak would be double), and the
OpenAI-format deployment billed identically from the pending
model_info (no cost-map row involved). The four 03x re-runs refreshed
the live tool configs (13 stale-config failures cleared); grafana
re-provisioned. Validation **207/0/0** (up from 187 — the pending-path
checks).

Oracle pass: PASS, 0 HIGH / 0 MEDIUM — emission byte-equivalent where
intended (sandbox-diffed old vs new for both models × both formats),
the YAML flow mapping valid under host PyYAML, the container's own
yaml.safe_load, and LiteLLM's billing engine (fed the catalog's exact
JSON through get_billed_token_rates: peak at Beijing workday 09-12/
14-18, off-peak at lunch/evening/weekend/early-morning — semantically
correct, not just syntactically); the pending premise verified against
the installed cost map; every count formula matches the emitted
config; validate_catalog rejected all five malformed variants thrown
at it; the rename complete with no mixed IDs. Two LOWs landed (the
stale double-count comment in 05's manual-block check; local loop
vars in the four catalog predicates — no caller was harmed, now
airtight); one deferred (the pending host-side check's dry-run skip is
broader than necessary — the count checks cover it).

## [2.6.19] - 2026-12-24

### The rea version detection reads '' on pi-shadowed machines — the check now launches rea the way the registrations do

Found in review (the user's fresh-machine install): validation reported
"✗ rea-agents version '' != pinned 6.10.1" after a bootstrap install,
reading like a non-pinned install. The diagnosis: the install WAS pinned
(npm gets rea-agents@6.10.1) and the registrations were always safe —
rea setup pins `command: [/usr/bin/node, /usr/bin/rea, mcp]` in all four
client formats (verified live). What broke is the DETECTION: `rea
--version` launches rea via its `#!/usr/bin/env node` shebang, which
re-resolves node from PATH — and pi's installer puts its too-old managed
node first on PATH in fresh shells (03d's own hint admits the .bashrc
entry). Under the old node rea crashes, stdout is empty, and the version
reads as ''. The check was testing a different launch path than the
agents actually use.

- **rea_reported_version()** (helpers/versions.sh): the shared reader
  that launches rea through an explicit floor-qualified node (candidate
  order matches prereq_ensure_node_mcp: system node first, pi-managed
  skipped, >= NODE_MCP_MIN_VERSION) — the same node rea setup ran under,
  i.e. the one the registrations pin. Replaces all four former
  `rea --version` sites: 05's H2 check, update.sh's version reader (its
  rea row read "(not installed)" on shadowed machines and re-installed
  on every update run), 04's pre-install detection and post-install
  re-read.
- **04 now verifies the version after install**: npm's rc 0 says nothing
  about runnability — a shadowing stale binary or a broken node would
  previously register a broken rea silently; now the bundle fails loudly
  ("installed but reports 'X' != pin — skipping REA bundle").
- **05's H2 empty case** now fails with the real diagnosis (no usable
  node; the registrations pin their own — re-run 04) instead of the
  confusing "version ''".

Proof: a faithful shadow simulation (a crashing old node first on PATH):
the old detection reads '' (the user's exact failure); the helper reads
6.10.1 under the same shadow. update.sh's row reads 6.10.1 / up to date
(pinned); 04's dry-run reads "already installed"; validation 187/0/0
with H2 passing via the registration's launch path. H7 (rea doctor)
already forced the registered node's PATH — H2 was the missed site.
Nothing to repair on the affected machine: the install and registrations
were always correct; the fix is detection-only.

Oracle pass: approved, 0 HIGH — the claims reproduce exactly; all seven
focus points verified (sourcing order, the helper's guards, 04's return-1
callers, H2's branch order, update.sh's empty row, the candidate-order
match with prereq_ensure_node_mcp, no uncovered rea sites). Its MEDIUM
(the helper's unguarded version capture — a latent set -e trap
contradicting versions.sh's own contract) fixed with the || true guard,
proven under set -euo pipefail + the shadow; two LOWs landed (the
pi-managed-skip simplification comment, H2's empty-case wording), two
deferred (the write-only REA_STATUS/DRAWIO_STATUS dead state —
pre-existing; 04's summary gap on the new failure branch — the warn
covers it).

## [2.6.18] - 2026-12-24

### The agent bundles become an explicit prompt in bootstrap's scope menu

Found in review: selecting "all tools" in bootstrap's interactive menu
rode the agent bundles (companion skill + REA + drawio) in silently —
the only opt-out was the --no-bundles CLI flag, which an interactive
user in the menu flow never sees. The bundles are now an explicit
[Y/n] prompt (default yes, per the user's call) after the tool
selection:

- Fires only when agent tools are selected; a LiteLLM-only scope
  shows "no (nothing to install into)" without asking.
- A "no" skips everything step 04 would install (the companion skill
  via --no-skill, REA + drawio via --no-bundles); the scope summary
  and the prereq list reflect the choice before the Proceed confirm.
- The CLI flags keep winning: --no-bundles/--no-skill with the menu
  skips the prompt for their components; a "yes" never re-enables a
  flagged-off component. Non-interactive runs (--yes, --tool=,
  bootstrap-dispatched) are unchanged — the flag contract stands.
- Per-iteration: a "Let's try again" retry re-asks, and only the
  accepted selection commits.

Verified by pty-driven menu runs (the prompts read /dev/tty): all
tools + "no" → 04 gets --no-skill --no-rea --no-drawio; all tools +
"yes" → 04 bare; LiteLLM-only → no prompt, all skips; --no-bundles +
menu → the flag wins, no prompt; the retry path re-asks (2 prompts
shown) and the final choice commits. Docs synced (INSTALLATION's flow
description + step-04 section, README ×2).

## [2.6.17] - 2026-12-24

### The install-UX standardization — every long step spins, every completion carries its time

The user watching a fresh-machine bootstrap asked for two things: the
health wait still in the old dot-progression format ("standardize it —
keep the done [time] format"), and a review of the rest of the
pipeline's UI. A fresh-oracle audit against AGENTS.md's own CLI UX
standards found 20 items; 16 landed. Skipped with reasons: the
spinner's done [Ns] line IS the completion (the standardization
itself), 05's "VALIDATION PASSED" is the canonical doc-load-bearing
string, and the sub-second single-curl downloads the reviewer
accepted as borderline.

- **02's health wait**: the dot-progression is gone —
  litellm_health_poll runs under the shared spinner ("Waiting for
  LiteLLM to become healthy (up to 180s)... done [25s]"), the failure
  taxonomy preserved (DB-auth → the ALTER USER recovery, crash-loop →
  logs, budget-exhausted → the migration hint).
- **The silent gaps, spun**: npm_install_global (all 5 call sites —
  codex, claude-code, pi, rea-agents, @drawio/mcp), the opencode +
  slim installs, the apt index update, the Docker daemon start (the
  ~45s method chain), the pi.dev installer fallback, update.sh's
  version check + docker pull. A fresh install now shows a spinner
  with elapsed seconds at every step that takes more than a moment.
- **The consistency fixes**: the DRY RUN banner standardized on
  log_warn (01, 05 changed; 02 gained one); 01's summary pairs
  re-aligned via printf %-22s (the column drift the user pasted);
  02's label-value pairs via printf %-18s + the port-conflict
  section header + the MaaS pre-flight spinner; 05's raw echo →
  log_error + the C3 retry's dim progress line; 03a's completion
  box → the single log_ok line (matching 03b/03c/03d); uninstall's
  menu N) format + the [none] hint + blank lines before prompts.

Verified: bash -n on all 11 files; the selftests (03a 7/7, update.sh
19/19); the live re-runs (02's header/pairs/spinner/health fast path,
01's aligned summary, update.sh's table after the spinner, 05's
mutual-exclusion log_error + exit 1); the full validation **187/0/0**.

## [2.6.16] - 2026-12-24

### Fix: the spinner's completion line left the frame's tail behind

The 2.6.15 spinner's "done" line was shorter than the final spinner
frame, so the frame's tail survived the carriage return — users saw
"Pulling PostgreSQL 16.16-alpine3.25... dones]" instead of a clean
done. The completion lines now carry the elapsed ("done [42s]") —
the step's duration is the last useful thing to say, and the longer
line also fully overwrites the frame (self-clearing, no escape
sequences needed). The failed line matches ("failed [12s]").

Verified by terminal emulation (the rendered line = content after the
last carriage return): fast step done [0s], two-second step
done [2s], failing step failed [0s] — all clean, no residue.

## [2.6.15] - 2026-12-24

### Show the image pull — per-service progress + elapsed seconds on every spinner

A fresh-machine install sat at "Starting containers... /" looking
stuck — `up -d` buries the entire image pull behind one spinner, and
on a first run the pull IS the install (LiteLLM's image alone is
~1.5 GB, the full set ~2-3 GB; many silent minutes on a typical link).

- **02_litellm.sh**: images are now pulled per-service BEFORE `up -d`,
  each with its own spinner ("Pulling LiteLLM v1.115.0... [42s]") and
  a dim "already present" skip for cached images — the user sees
  exactly which image is in flight. Sequential on purpose: the visible
  order (small db first, the big LiteLLM image second) is the
  feedback; total time is bandwidth-bound either way. A failed pull
  now names the image and points at network/registry reachability.
- **common.sh**: `run_with_spinner` shows elapsed seconds next to the
  spinner frame — every multi-minute step (docker install, npm
  installs, pulls) now looks alive instead of stuck.
- The dry-run preview mentions the pull phase; the phase itself sits
  after the dry-run exit (no docker calls in dry-run).

Verified: syntax; the live idempotent re-run (4× "already present",
`up -d` no-op, the elapsed spinner live); the fresh-clone dry-run
purity; the DinD sandbox fresh-install lifecycle as the end-to-end
gate (the per-image pull runs for real there — 4 images, per-image
spinners, on a pristine machine).

## [2.6.14] - 2026-12-24

### Fix: the fresh-install crash in 02 — configs/litellm/ no longer exists on a fresh clone

Found on a real fresh machine (bootstrap died at step 02): the config
write failed with "No such file or directory" because `configs/litellm/`
has had nothing tracked under it since 42f2d56 removed `entrypoint.sh`
(2026-12-11) — git clones no longer create the directory, and 02 never
created it before writing `config.yaml`. Dev machines had the directory
from past runs, which masked it; the stage-4d sandbox tests passed
because U1 installed at the 1.36.4 tag (both files still tracked) and
U2 upgraded over that existing state — no run ever did a fresh clone
at post-42f2d56 HEAD until a user did.

- **The fix**: `mkdir -p` the config's parent before the write block,
  skipped in `--dry-run` (the no-changes contract).
- **The class swept**: every other writer creates its target —
  03a:356, 03b:163, 03c:167, 03d:286, skills.sh:40/131,
  mcp.sh:47/191/271; `.githooks/` is tracked; bootstrap's only
  repo-relative write is the lock file at the project root. 02 was the
  single gap.
- **Verified end-to-end in the DinD sandbox**: the pre-fix run
  reproduced the user's crash exactly on a pristine machine (banked at
  `sandbox-lifecycle/u1-fresh.log:78`); the post-fix run completed the
  full lifecycle — fresh install U1=0, upgrade U2=0, uninstall U3=0,
  with the scoped validation **71/0/0** inside the sandbox. Unit level:
  a fresh clone at HEAD flows through `02 --dry-run` clean and pure
  (no directory created); the exact fixed write block proven against
  the absent directory (write OK, 644).

## [2.6.13] - 2026-12-23

### The polish sweep — the deferred inventory closed (10 ride-next-bump items + D1/D2/D3/D8)

The full deferred inventory from the 2.6.5 council, plus four of the
stage-4b D-items, in one pass. No component bumps — repo layer only.

**Scripts:**
- **bootstrap.sh** (the data-loss-adjacent one): the two swallowed
  uninstall failures (`|| true` before the fresh-reclone's `rm -rf`)
  now capture the exit code and warn loudly — leftover Docker state
  is no longer discovered by surprise.
- **05_validate.sh**: the Grafana panel count is now **derived from the
  repo's dashboard JSON** (`configs/grafana/dashboards/main.json`,
  rows + viz split computed at check time) — the hardcoded-"43" churn
  class is dead; the pricing-drift check's docker calls are now
  **--dry-run-gated** (purity: dry-run = structure checks only; the
  skip is a warned-skip, consistent with the container-not-running
  path).
- **mcp.sh**: the inline `stat -c` → the shared `file_perms` helper
  (BSD-portable).
- **uninstall.sh**: `--help` is a heredoc, not `sed -n '2,16p' "$0"` —
  robust to header edits.
- **03d_pi.sh**: the drift hint targets the homologated pin (what
  update.sh delivers); upstream latest is shown only as the dim review
  trigger — the homologation directive's display pattern.
- **03a_opencode.sh**: `HUAWEI_MAAS_API_BASE` now reaches the direct
  provider's `baseURL` at render time (a custom region flows through;
  byte-identical output with the default — verified against the live
  config).
- **keys.sh (D1)**: the mint retry/backoff was dead for exactly the
  transient failures it exists for — a connection-level failure killed
  the caller via `set -e` before the retry ran. `|| true` on the
  response capture; the loop now backs off and reports cleanly.
- **keys.sh (D2)**: `update_env_var`'s temp is now same-dir
  (`mktemp "$project_dir/.env.XXXXXX"`) — the final `mv` is an atomic
  rename, not an interruptible cross-device copy; `/.env.*` added to
  .gitignore (root-anchored; the tracked `configs/.env.template`
  unaffected).
- **keys.sh + 03a-03d (D3)**: a failed virtual-key probe no longer
  conflates gateway-down with invalid-key — the shared
  `warn_vk_probe_failure` probes `/health/liveliness` first; all 8
  fall-through sites now say which it was.
- **04_skills_mcps.sh (D8)**: install-side flags in `--remove` mode
  (which exits before the install path) now warn instead of silently
  ignoring — `--strict` included.

**Docs & configs:**
- **skills/drawio/UPSTREAM.md**: the 1.12.0-vs-pin-1.13.1 factual error
  fixed — and the re-verification found more than a stale number:
  upstream `main` has since restructured (`skills/drawio/` →
  `plugins/<agent>/skills/drawio/`) and `SKILL.md` has evolved (Mermaid
  authoring); `find-shapes.js` remains byte-identical. The vendored
  copy is the 1.12.0-era file and still works; re-vendoring is now a
  recorded, deliberate decision (the Updating section documents the new
  upstream layout and the `mermaid-to-drawio.js` question).
- **configs/.env.template**: now an exact structural mirror of
  01_env.sh's heredoc output (headers, comments, var order — verified
  by diff); the explanations it carried live in REFERENCE (the
  single-key rate-limit note, REFERENCE.md:48).
- **AGENTS.md**: Project Structure now records `docs/review/stage-5/`.
- **TOOLS.md (the opencode cache-hit review)**: the TUI's live
  cache-hit display (default since opencode 2.6.0) verified accurate
  end-to-end — a live cold/warm pair matched the LiteLLM spend rows
  exactly (prompt_tokens = opencode input + cache.read; cost identical
  to 8 decimals — both apply MaaS's 18.6% cache-read price); the
  dashboard's ratio panel reads the same counters. Convention recorded:
  opencode's "input" excludes cached tokens, LiteLLM's `prompt_tokens`
  includes them. glm's automatic cache noted as best-effort (a warm
  turn observed reading less cache than the cold turn before it).

Verified: syntax on all 10 touched scripts; 03a selftest 7/7;
update.sh selftest 19/19; `--help` heredoc live; the D8 warning live;
`05 --dry-run` purity (pricing drift skips, 139/0/1 of 140); the 03a
render byte-identical vs the live config; the template mirror exact;
the full validation **187/0/0**.

## [2.6.12] - 2026-12-23

### The round's closing polish — the repo layer vs the 2.6.6–2.6.11 deltas

A delta review of the repo's own layer (validator + scripts + docs)
against the round's six behavioral deltas. The validator came back
clean — it never reads spend logs (all smokes are direct HTTP curls;
the pricing-drift check reads the in-container cost map), so the
1.115.0 flush cadence creates no flakiness; the 43-panel count, the
removed-metric sweep, the DB-schema claims, and the codex advisory
surfaces all verified current. The fixes landed:

- **SKILL.md's spend-verification runbook** (the review's HIGH): the
  procedure's whole point is judging a just-made request, but since
  litellm 1.115.0 rows flush on a ~10s async queue cadence (worst
  case ~25s) — a reader checking seconds after a request would see
  no row and conclude the billing failed. The flush-delay note added.
- **REFERENCE's caching prose** (MEDIUM): the stale 3c-era
  ~23k-token figure → the 2.6.10 re-measurement (~15.7k prefix, 98.1%
  cache-read); TOOLS.md's caching cell now carries the ~10s flush
  hint too.
- **REFERENCE's effort-mapping straggler** (pre-existing, the 3d
  sweep's miss): "`low` = enhanced, `high` = deep" → the official
  mapping (`low` = lightweight, `high` = enhanced, `max` = deep).
- **03a's selftest fixture** bumped to the 3.0.10 string (cosmetic —
  a fresh reader mistook the synthetic 3.0.9 input for a stale pin).
- **TOOLS.md's status header** — the thrice-flagged "verified against
  the 2.5.0 stack" line now says "re-verified per component bump
  through the project 2.6.11" (closes the recurring ride-next-bump
  item).

Verified: 03a's selftest 7 fixtures; the full validation **187/0/0**.

## [2.6.11] - 2026-12-23

### pi 1.10.0 → 1.11.0 (the homologated bump — the round closes)

The final unit of the second homologation round. One upstream minor:
models.json gains optional `"type": "classifier"`/`"type": "image"`
model entries (decision and image models) — backward-compatible
(older versions ignore `type`; new pi accepts our chat entries
unchanged), plus `classifierModelOverrides`/`imageModelOverrides`
(both unused here), rendering performance (streaming frames, long
transcripts), file-link and Unicode-path handling fixes, and new
upstream models (unused — our provider is LiteLLM).

- **The documented deviation, exercised**: this install is
  dev-managed (`~/.pi/agent/bin/pi`), so update.sh routes to pi's own
  self-updater — which delivered 1.11.0, matching the pin this time.
  The `PI_VERSION` pin is honored by npm installs (03d's primary
  path).
- **Verified on 1.11.0**: `pi --print` answers through the gateway;
  03d re-run (LiteLLM provider, 2 models available); the full
  validation **187/0/0** (F-section).
- Rollback: `npm install -g @earendil-works/pi-coding-agent@1.10.0`
  (npm-managed installs). The dev-managed install has **no CLI version
  rollback** — `pi update` always delivers upstream latest (the
  positional is an extension source, not a version); the prior release
  is retained at `~/.pi/agent/install/releases/1.10.0/` for a manual
  restore.

## [2.6.10] - 2026-12-23

### claude-code 2.1.353 → 2.1.357 (the homologated bump — the crown jewel re-proven)

2.1.354 is the substantive batch: the **prompt-cache-miss fix after a
restart** in `claude -p` and Agent SDK sessions (a system-prompt hint
that came and went broke cache reuse — our crown jewel's exact
mechanism), the NUL-bytes-behind-gateways fix (a command printing
`find -print0` output previously failed every later message), the
END_TURN-in-caps auto-mode fix, and the npm-update backslash-path
regression fix. The Opus/Sonnet 5.6 model machinery doesn't touch
this stack (the aliases are pinned via `ANTHROPIC_DEFAULT_*_MODEL`).
2.1.355–357 are "bug fixes and reliability improvements" upstream
(no public detail).

- **The crown-jewel re-verification**: prompt caching through claude
  2.1.357 + litellm 1.115.0 — the warm continued turn read **15,360
  of 15,662 tokens (98.1%)** at cache-read price: **$0.0046 vs
  $0.0212 cold — 4.65× cheaper** (the cold run itself caught 1,280
  tokens of residual prefix cache). The metadata jsonb remains the
  instrument; the ~10s queue flush accounted for.
- **Verified on 2.1.357**: `claude -p` smokes clean; session memory
  across `--continue` (424242 recalled); the model anchors still
  recognized (03c re-run — sonnet→claude-glm-5.3,
  haiku→claude-deepseek-v4.1-flash-1017); the full validation
  **187/0/0** (E1-E4).
- 02_litellm.sh's cache_control_ttl provenance comment refreshed to
  the 1.115.0/2.6.10 re-verification (the litellm unit's deferred
  L2, closed here with the cold-pair re-proven).
- Rollback: `npm install -g @anthropic-ai/claude-code@2.1.353`.

## [2.6.9] - 2026-12-23

### codex 0.179.0 → 0.180.0 (the homologated bump)

One upstream minor: `--effort` (plus `--verbosity`,
`--reasoning-summary`, `--service-tier`, `--approvals-reviewer`,
`--web-search`, memory-read control) now works in `codex exec`/`review`
— additive; the persistent `model_reasoning_effort = "high"` config is
unchanged. More Linux sandbox enforcement hardening (symlinks, bind
mounts, concurrent-run mount points). No config-schema changes for
this stack's keys.

- **A new benign exec advisory**: 0.180.0 prints "This thread is
  configured to ask a human for approval" in non-interactive exec
  (absent on 0.179.0) — the default approval policy (`on-request`)
  meeting exec's auto-reject. The config deliberately leaves the
  policy at the default (correct for interactive use); an explicit
  `approval_policy` silences it but would change the interactive
  posture, so the advisory is documented instead. The smokes pass
  through it; the auto-approval-review default for workspace-write
  sessions doesn't apply (exec defaults to the read-only sandbox).
- **Verified on 0.180.0**: `codex exec` answers cleanly (no config
  warnings — the `[agents]` key still silent); `--effort low` works;
  03b re-run (VK reused, default model glm-5.3); the full validation
  **187/0/0** (D1-D4 incl. the Responses-API smoke through the
  `use_chat_completions_api` bridge, H6 TOML parse).
- Rollback: `npm install -g @openai/codex@0.179.0` (reproducible).

## [2.6.8] - 2026-12-23

### opencode 2.6.4 → 2.6.7 + slim 3.0.9 → 3.0.10 (the coupled bump)

One unit by design: slim 3.0.10 lifts its `engines.opencode` floor to
>= 2.6.0 ("require OpenCode 2.6.0"), so `OPENCODE_MIN_VERSION` moves
2.4.3 → 2.6.0 in the same breath (the pin 2.6.5 set, lifted per its
own "bump together with SLIM_VERSION" contract). update.sh ordered
opencode before slim and re-ran 03a; the plugin entry reads
`oh-my-opencode-slim@3.0.10`.

- **The council flow — slim 3.0.10's headline fixes, verified live**:
  three seats dispatched (alpha/beta/gamma with session IDs), the
  orchestrator waited for their replies before the synthesis call
  (the #1999 join-native-seats-before-synthesis fix working), the
  synthesis ran with the Seats line, consensus delivered.
- **The effort path on 2.6.7**: opencode now reads
  `reasoning_effort_levels` from LiteLLM's `/v1/model/info` — ours
  declare none, so the per-agent variants still apply; verified
  empirically (a thinking prompt through the gateway shows reasoning
  tokens in the spend row; a trivial one doesn't — the model's
  choice, as ever).
- **The model list intact**: the 2.6.7 models.dev enrichment adds
  opencode-catalog rows without touching our LiteLLM/Huawei-MaaS
  entries.
- **Verification-method note**: `opencode run` connects to the
  running background server by default — on this box that's this
  session's 2.6.4 daemon, so version-specific smokes must pass
  `--standalone` (a private server) to actually exercise the new
  binary; the spend rows' `user_agent` is the tell.
- **Routing note re-confirmed**: `--model Huawei-MaaS/<model>` uses
  the direct-to-MaaS provider (no gateway spend row, by design — the
  second preset); the default path goes through LiteLLM.
- **Verified**: the full validation **187/0/0**; the host plugin SDK
  unchanged at 1.17.13 (the skew watch-item holds); six floor
  references synced to 2.6.0 (REFERENCE ×4, INSTALLATION, SKILL).
- Rollback: `npm`/installer pin 2.6.4 + `SLIM_VERSION` 3.0.9 +
  `OPENCODE_MIN_VERSION` 2.4.3, re-run 03a.

## [2.6.7] - 2026-12-23

### litellm 1.114.1 → 1.115.0 (the homologated bump — the accounting change watched)

The biggest review of the round: a MINOR (via 1.114.2). The headline
upstream change is `fix(accounting)!: use the spend queues for ordinary
requests unless use_spend_logs_ledger is true` — the spend-log write
path this stack's caching verification reads.

- **The accounting gate passed**: both wire formats' rows land in
  LiteLLM_SpendLogs with the correct model (`custom_openai/glm-5.3`,
  call_type `anthropic_messages` for the passthrough) and the metadata
  jsonb fully intact — `usage_object` (with
  `prompt_tokens_details.cached_tokens` and the nested
  `cache_read_input_tokens`), `cost_breakdown`. The caching instrument
  survives. Observable
  change: rows now flush on the queue's ~10s cadence instead of
  per-request (a row appeared ~13s after its request; worst-case lag
  runs to ~25s) — verification reads should wait a beat longer.
- **Both 1.114.2 "action required" features are non-events**: spend
  reconciliation and prompt-cache alerts (now behind
  `LITELLM_ENABLE_EXPERIMENTAL_*` flags) — this stack uses neither.
  The two other `!`-marked upstream changes are non-events too:
  native `/v1/responses` reasoning-mode checks (our OpenAI-format
  deployments ride the `use_chat_completions_api` bridge; the
  passthrough declares no `/v1/responses`) and gateway artifacts
  (unused).
- **Gateway-relevant fixes absorbed**: pass-through grant/deny
  matching on the forwarded route, `/v1/messages` SSE lines without a
  space after the colon (streaming smoke: 10 SSE events, full
  lifecycle), recovered-provider-400 reporting on `/v1/messages`,
  key-hash stamping into `metadata.user_id`, per-output-token
  streaming-latency measurement.
- **Verified on 1.115.0**: chat + messages requests answer; the full
  validation **187/0/0** (A-section health, A5b passthrough smokes,
  the pricing-drift check against the running container's cost map);
  **all 20 dashboard metric families alive** (the upstream-removed
  `litellm_proxy_failed_request_metric_total` is used by no panel);
  the 43-panel dashboard intact. Pre-upgrade pg_dump banked
  (690MB, 125 tables + 8 views).
- Rollback: revert the compose pin to v1.114.1 and `docker compose
  up -d litellm`. The DB schema DID move (1.115.0's migrations add 6
  tables — Artifact*/ChatUI*/OrganizationBudgetEmail); a pin-revert
  leaves them orphaned and harmless (1.114.1 ignores them) — restore
  the dump only if a clean schema is wanted.

## [2.6.6] - 2026-12-23

### grafana 13.4.0 → 13.4.1 (the homologated bump — security first)

The first unit of the second homologation round (the council-confirmed
order, grafana pulled ahead of litellm because this patch is a pure
security release). Seven CVEs fixed upstream (Git Sync, provisioning,
dashboards — including a constant-variable self-reference crash — and
public dashboards cross-org rendering), none exploitable on this
stack's localhost-only, single-admin deployment, but security patches
don't linger behind a six-unit sequence.

- **Verified on 13.4.1**: container healthy; the 43-panel dashboard
  provisioned and intact through the restart (the 2.6.5 recalibration
  survives — RPM thresholds 140/200 read back through the API); the
  full validation **187/0/0** (C-section: Grafana reachable,
  Prometheus datasource, panel count).
- Applied via update.sh's compose-pin path (pull + restart); the
  versions.sh example-tag comment refreshed to 13.4.1.
- Rollback: revert the compose pin to 13.4.0 and `docker compose up -d
  grafana`.

## [2.6.5] - 2026-12-22

### The council polish pass — staleness swept, three units, one batch

A three-seat council review (validator+scripts / docs / configs+compose,
synthesized) of the post-2.6.4 repo for staleness and polish. Verdict:
strong shape, but don't freeze unchanged — 10 fix-now items, delivered
as three units. No HIGH code defect; the validator's bookkeeping is
structurally drift-proof; the compose/env contract coherent.

- **Unit A — scripts safety/security** (`27152e2`): the empty-array
  class closed (bash 4.2/4.3 — the advertised floor — treats an empty
  `"${ARR[@]}"` under `set -u` as unbound, killing the default flagless
  install at step 03a; the three bootstrap call sites get the guarded
  idiom, plus two same-class edges — empty `--tool=` now rejected at
  parse time in bootstrap/uninstall, the uninstall nums loop guarded);
  the two virtual-key-bearing URLs moved into curl `--config -`
  heredocs (VKs no longer in the process list); OPENCODE_MIN_VERSION
  lifted 2.3.0 → 2.4.3 (slim 3.0.9's real engines.opencode floor,
  verified live) with six doc references synced. Proven on bash 4.3;
  oracle swept all 57 array expansions and every secret-bearing call —
  the class is fully closed.
- **Unit B — docs provider-semantics consolidation** (`0557d5f`):
  REFERENCE.md still described the retired pre-3c `anthropic/`
  provider design in six places — rewritten to the live mechanism
  (`custom_openai/` + native `/v1/messages` passthrough, Bearer auth),
  both architecture diagrams fixed (alignment preserved), the display
  note re-verified live via /model/info, the cache price corrected
  (~10% → 18.6% glm / ~2% deepseek), three stragglers swept, and the
  MaaS-upstream auth row now states both official headers.
- **Unit C — dashboard recalibration** (this commit): the two headline
  capacity panels were calibrated to the retired 3-key topology —
  red at 600 RPM / 12M TPM vs the real single-key ceiling of 200 RPM /
  4M TPM, staying green ~3× past the actual 429 threshold. Now
  yellow/red at 140/200 RPM and 2.8M/4M TPM (70%/100% of the real
  per-account-per-model pool: 100 RPM / 2M TPM × 2 models); five
  mutually-inconsistent multi-key tooltips rewritten to the single-key
  facts (4 deployments = 2 models × 2 wire formats; claude-* aliases
  share the pools); two cache-price descriptions corrected to 18.6% /
  ~2%. Live-verified through Grafana's API after the provisioning
  reload.

Validation: 187/0/0 after each unit; update.sh --selftest 19 fixtures;
bash 4.3 class proof; the Grafana API propagation check. Fresh-oracle
passes on Units A and C; Unit B doc-only per AGENTS.md. Unit C's
oracle caught one more multi-key relic the sweep missed (panel 29's
"adding API keys" remediation advice — adds zero capacity under the
per-account pool) plus two "every key"→"every deployment" wording
LOWs; all three fixed in this commit.

**Deferred (ride the next bump, per the council's batching):**
03d's drift hint shows npm latest not the pin; mcp.sh inline stat (BSD
portability); 05's hardcoded panel count "43" (derive from JSON);
05's pricing-drift check not --dry-run-gated; uninstall --help via
sed line-range (fragile); bootstrap's uninstall-failure `|| true`
before rm -rf (warn at minimum); TOOLS.md:7 status line ("2.5.0" vs
per-bump re-verifications); AGENTS.md Project Structure omits
stage-5; skills/drawio/UPSTREAM.md says 1.12.0 vs pin 1.13.1;
opencode.json.template baseURL hardcoded (custom
HUAWEI_MAAS_API_BASE never reaches the direct provider); .env.template
section headers diverge from 01_env.sh output. Accepted as-is: the
pg_dump one-liner ×4 (intentional convenience), no CI (local
05_validate.sh is the model), placeholder substring checks,
non-local globals in update.sh, cosmetic indent drift.

## [2.6.4] - 2026-12-19

### claude-code 2.1.347 → 2.1.353 (the homologated bump)

The final unit — and the most gateway-relevant upstream batch of the
four: 2.1.348 fixed thinking-block replay on non-Claude models behind
gateways (our exact glm/deepseek passthrough shape) and beta-header
403 loops; 2.1.352 fixed "Prompt is too long" cascades on gateways and
tool-call missing-parameter behind gateways; 2.1.353 changed the auth
header on ANTHROPIC_AUTH_TOKEN + custom-base-URL setups (x-api-key →
Authorization: Bearer — transparent through LiteLLM, verified live).

- **The crown-jewel re-verification**: prompt caching works through
  the final claude + final litellm — the warm continued turn read
  15,360 of its 15,440-token prefix (99.5%) at cache-read price
  ($0.0043 vs $0.0217 cold — **5.05× cheaper**, reproducing the 3c
  claim; MaaS's cache-read price is 18.6% of input, not Anthropic's
  10%). Reading it: the spend logs' prompt_tokens COLUMN aggregates
  cached tokens (the API cold-pair's input 31 + cache_read 5,184
  logs as 5,215) — the raw split lives in each row's `metadata` jsonb
  (`cache_read_input_tokens`, `prompt_tokens_details`).
- **Verified on 2.1.353**: `claude -p` smokes clean (the Bearer-auth
  change transparent); session memory across `--continue`; the model
  anchors still recognized (03c re-run — sonnet→claude-glm-5.3,
  haiku→claude-deepseek-v4.1-flash-1017); the full validation **187/0/0** (E1-E4).
- **Upstream review note**: the plan's target was 2.1.352; upstream
  moved to 2.1.353 during the sequence — the homologation design
  absorbs this (the review covers what's current; 2.1.353's changelog
  reviewed before the pin).
- Rollback: `npm install -g @anthropic-ai/claude-code@2.1.347`.

## [2.6.3] - 2026-12-19

### codex 0.177.4 → 0.179.0 (the homologated bump)

The lowest-risk of the four — two upstream minors of TUI features and
sandbox hardening (symlink restriction preservation, retry approval
separation), no config-schema changes for this stack.

- **Verified on 0.179.0**: `codex exec` answers cleanly with **no
  config warnings** (the `[agents] enabled = false` template key is
  silent — the 0.177.4 `multi_agent` deprecation note updated); the
  full validation **187/0/0** (D1-D4 incl. the Responses-API smoke
  through the `use_chat_completions_api` bridge, H6 TOML parse);
  03b re-run after the npm update (the council's gap — update.sh
  does not re-apply codex config — closed by running it; idempotent,
  VK reused).
- Rollback: `npm install -g @openai/codex@0.177.4` (reproducible).

## [2.6.2] - 2026-12-19

### opencode 2.5.1 → 2.6.4 (the homologated bump)

The biggest of the four — and the one with known behavior changes
already in hand from the 4d sandbox finding.

- **The plugin-entry question, resolved**: 2.6.4 writes string-shaped
  plugin entries, but it **reads the object-shaped entry** slim 3.0.9's
  installer leaves in place — slim loads and functions fully on 2.6.4
  (the 4d evidence only proved the write shape; the read path is now
  proven live). No forced rewrite needed; B3's dual-shape check
  accepts the surviving object form.
- **Verified on 2.6.4**: slim's custom tools register (marketplace_*,
  interview_submit_state, skill, execute); a real run through the
  orchestrator preset (glm-5.3); the image path (a --file image run
  answered, no 400 — the 2.5.1 modality fix holds); **the full council
  flow** — three councillor seats dispatched (alpha/beta/gamma), the
  synthesis agent run, unanimous consensus returned; and the full
  validation 187/0/0.
- **The plugin-SDK skew is unchanged**: 2.6.4 still bundles
  @opencode-ai/plugin 1.17.13 (same as 2.5.1) — the 3a watch-item
  holds as-is.
- **The invocation note**: `opencode run --agent council` runs the
  synthesizer directly (no seats — by design; the orchestrator
  dispatches the seats per the council mode) — the correct smoke is
  asking the orchestrator to run a council.
- Rollback snapshot banked (the 2.5.1 configs); TOOLS.md's version
  note and the skew watch-item carry the 2.6.4 state.

## [2.6.1] - 2026-12-19

### litellm 1.113.2 → 1.114.1 (the homologated bump)

The first component review through the homologation flow: the compose
pin bump is the review commit, `update.sh --all` applied it (pull +
recreate), and the full battery re-proved the stack on the new image.

- **Why 1.114.1, not 1.114.0**: 1.114.1 fixes a 1.114.0 startup
  regression (`TypeError: NoneType takes no arguments` without
  a2a-sdk — this stack does not ship a2a-sdk, so 1.114.0 alone would
  have broken startup). Also relevant to this stack: spend-log rows
  with wrongly-typed fields are no longer dropped, and the 1.114.x
  "action required" items (MCP OAuth URL validation, guardrails
  changes, Content-Type matching) do not apply — no LiteLLM MCP
  gateway, no guardrails, proper Content-Types.
- **Verified on 1.114.1**: full validation **187/0/0** (the pricing
  drift check passed — the bundled huawei_maas cost map still matches
  the catalog); the running container tag matches the pin; every
  Grafana dashboard expression's metric still exports series (the
  bare-name spot-check scare was descriptions, not expressions); and
  the **prompt-caching cold-pair still works** — the warm call read
  5184 `cache_read_input_tokens` through the claude-* passthrough
  (the crown-jewel re-verification).
- **Pre-flight**: `pg_dump` banked before the bump (848 MB, 123
  tables — forward-only Prisma migrations make image-only rollback
  unsafe); the image tag was pulled before the pin edit.
- **Docs**: REFERENCE.md's metric-family note and 02_litellm.sh's
  cache_control_ttl comment now carry the 1.114.1 re-verification.

## [2.6.0] - 2026-12-19

### Homologated component versions — update.sh + the one-liner

The repo now defines a **homologated set** of component versions, and
update.sh brings the live stack to that set — never to upstream latest.
A component only moves through its own review (changelog check →
validation), which bumps its pin; update.sh is the sole applier. This
closes the "latest escapes the review" hole for good: `--all` is safe
by construction (it only applies reviewed pins), and a fresh install
lands on the reviewed set instead of whatever upstream shipped that day
(the exact mechanism behind the opencode 2.6.4 plugin-entry surprise).

- **helpers/versions.sh**: the coding tools gain homologated pins —
  `OPENCODE_VERSION`, `CODEX_VERSION`, `CLAUDE_CODE_VERSION`,
  `PI_VERSION` (slim + the bundles were already pinned; Docker images
  stay compose-native — the compose pin is the target update.sh applies).
- **update.sh**: `--check` shows a current-vs-homologated table (Docker
  rows: current = the running container's tag, so an un-applied pin edit
  is visible — closing the "no running-tag check" gap); upstream latest
  moves to a dim informational block (the review trigger); the
  npm/curl/slim/docker methods install/apply the pinned versions
  (opencode's installer via `--version`, npm via `@<version>`, slim via
  `@SLIM_VERSION`, Docker via pull + up); **no method mutates repo files
  or commits anymore** — the `--no-commit` flag is removed together with
  the commit machinery it gated (the docker method's commit-before-pull
  hazard and the `.bak` pin-backup residue go with it).
- **03a/03b/03c/03d**: the installers install the homologated versions
  (03b/03c gain the versions.sh source). pi's dev-managed installer and
  self-updater deliver upstream latest and cannot pin — the one
  documented deviation (npm installs honor the pin).
- **bootstrap.sh**: the one-liner now upgrades the whole stack — after
  pulling, the existing-install path (both bootstrap entry modes) runs
  `update.sh --all` (homologating every component to the newly pulled
  repo's pins; a clean no-op when the pull brought no pin changes),
  invoked with AUTO_YES + `--no-validate` so bootstrap stays the single
  interactive surface and the pipeline's own 05 run is the single
  validation.
- **update.sh**: new `--no-validate` flag (skip the post-update
  validation offer — for callers that run their own validation); the
  proceed-confirm now honors AUTO_YES, keeping the `-y` contract
  end-to-end.
- **update.sh --selftest**: 19 fixtures (the --no-commit gating fixtures
  replaced by the upstream-drift relevance rule and the docker service
  parse).

## [2.5.1] - 2026-12-19

### Validator — the A3 health false positive, closed end-to-end

- **05_validate.sh A3**: the claude-* passthrough deployments' background
  health-probe 404s are now classified as the known structural shape —
  alongside the existing content-moderation classification — instead of
  "real errors". LiteLLM's health checker probes every deployment with a
  chat-completions request, which MaaS's anthropic endpoint does not
  serve, so the two `custom_openai/*` deployments 404 permanently by
  design (documented in the 3c review). The warn labeled "may be
  transient" since stage 3 was neither. Classification is tight
  (`custom_openai/*` model + `Error code: 404` + `APIG.0101`); any other
  error on those deployments still warns.
- **05_validate.sh A5b (new)**: the classification is now backed by a
  positive test — an unconditional `/v1/messages` smoke per claude-*
  model with the master key. Previously that path was exercised only by
  E4 (which requires the claude CLI installed and probed just one of the
  two models — `claude-glm-5.3`'s messages path was tested nowhere). The
  validator baseline is now a clean **187/0/0** (185 + the two A5b
  checks), so any *real* health regression is the only possible warn.
- **05_validate.sh A3 (hardening, from the fresh-oracle pass)**: the
  `/health` HTTP status is now captured — a non-200 response (401/500
  with a JSON error body) previously parsed as "no unhealthy endpoints"
  and false-passed; it now fails with an actionable message. The
  analysis was rewritten in jq (a dependency the script already ensures),
  removing the undeclared python3 dependency; a missing
  `unhealthy_endpoints` key or unparseable body now warns with a
  response-head diagnostic instead of passing.
- **CHANGELOG**: the four stage dossier paths gained the `archive/`
  segment (the same fix the stage-5 docs review applied elsewhere).

## [2.5.0] - 2026-12-18

### Stage 4 — Scripts end-to-end (the usage-case matrix)

All four phases gated and approved; dossiers in `docs/review/archive/stage-4/`.
Each phase passed a fresh-oracle quality pass; 4b additionally passed
a three-seat council review.

- **4a helpers**: the versions-manifest fold-in (SLIM_VERSION →
  versions.sh; slim_version() a one-liner; update.sh's sed + commit
  targets moved); run_with_spinner's predictable-path mktemp fallback
  dropped; `local attempt`; bundle_is_current's dest→src reverse
  check (deleted-upstream files no longer hide); the glm effort
  comment synced to the council-verified mapping; sourced-by lists
  corrected.
- **4b numbered scripts** (with the user adjustments): **07
  dashboard_shots + grafana_shots.py removed** (dashboard validation
  is done by the user in Grafana); **06_backup removed** (the DB is
  reproducible state — keys re-mint via 03x, spend history 30d-bounded;
  docs gain the manual pg_dump one-liner); **the .env credential
  record** — one organized file holding every login and secret, the
  four per-tool virtual keys recorded by 03a–03d via update_env_var,
  .env-first reuse chain, 01 preserves them, 05 gains record +
  G3-consistency checks; **04 --remove** (per-tool, per-bundle
  uninstall; --purge for the npm globals; [none]-default menu);
  05 hardening — block-scoped deployment_block replaces the grep -A 20
  distance checks, the claude-* passthrough drift checks (guards the
  ~5× prompt-caching win), pi declaration asserts, absent bundles
  pass-with-note, absent-tool sections auto-skip, CHECKS-array-derived
  counts; 03a --selftest (7 fixtures for the migration/merge jq);
  file_perms promoted to common.sh; the council round's fixes
  (post-unregister verification, ON_ERROR_STOP in the restore docs,
  the sk- format check on --virtual-key, the same-state count
  reconciliation 169→185 = +17−1).
- **4c orchestration**: bootstrap's Claude-key summary fixed (dead
  since 3c's AUTH_TOKEN move); **update.sh --no-commit** (the fold-in:
  apply updates, leave the pin changes for review); uninstall
  --bundles gains the shared-dir belt-and-braces; opencode session
  data prompted on uninstall (kept by default — the other three tools
  always preserved theirs); the --yes gates fixed (SKIP_CONFIRM, not
  AUTO_YES — the removal prompts never fired standalone); SKILL.md
  synced (single-key wording, the renamed .env section, the
  credential-record note + Recovery row).
- **4d the usage-case matrix**: 9 cases executed — fresh install
  @ main 1.36.4 and the real merge-scenario upgrade and full
  uninstall inside a DinD sandbox (the lifecycle green: the upgrade
  validated **201/0/2 of 203 inside the sandbox**, .env preservation
  exact); idempotent re-run (all four keys reused from .env); the
  update machinery + **update.sh --selftest** (15 decision-logic
  fixtures — the fold-in); per-tool uninstall previews; dry-runs
  everywhere; pty-driven interactive flows; the --skip flags.
  **Four real defects found and fixed**: prereq_ensure_docker on
  systemd-less systems (the daemon-start fall-through);
  the db healthcheck's missing start_period (the upgrade path's
  flakiness); 01_env's missing --dry-run; **opencode 2.6.4's
  string-shaped plugin entries broke the slim pin check — any fresh
  install at HEAD failed it** (fixed for both shapes; key evidence
  for the pending 2.6.4 update review).
- **Stage 5 (the pre-merge additions)**: **testing/** — the DinD sandbox
  lifecycle preserved as a permanent asset (`sandbox-lifecycle.sh`,
  parameterized --from/--to/--tools/--keep, + the best-practices README
  with the three testing layers and the nine practices earned by real
  4d failures); the full documentation review against 2.5.0 (nine
  findings fixed: the README's multi-key-era claims, the panel count,
  the archive paths, the virtual-keys header, the Admin-UI wording,
  the AGENTS.md structure); the docs/review dossiers archived under
  `archive/stage-N/` with plan.md as the canonical summary.
- **Post-merge follow-ups recorded** (each with its own review):
  opencode 2.6.4, codex 0.179.0, claude-code 2.1.352, litellm 1.114.0
  — via update.sh.

## [2.4.0] - 2026-12-18

### Stage 3 — Coding Tools (pre-merge component review)

All four phases gated and approved; dossiers in `docs/review/archive/stage-3/`.
A council review of every tool against the official MaaS + tool docs
consolidated the findings; all owner decisions implemented.

- **3a opencode + slim**: slim 3.0.8 → 3.0.9 (stability-verified on
  2.5.1). The image-400 root cause fixed host-side: opencode 2.5.1
  defaults modality-undeclared models to `[text, image]`,
  short-circuiting slim's armed interception — glm-5.3 now declares
  `modalities {input: ["text"]}` (both providers) +
  `experimental.subagent_depth: 2`; config debt cleaned (retired
  `backgroundJobs`, legacy `explorer.mcps`); `lsp: true` explicit;
  manual tests T1–T7 user-verified. **TOOLS.md created** — the
  five-tool capability/limitation comparison.
- **3b Codex**: installed 0.177.4, **lean per user directive** (no
  external MCP/skill registrations — `04_skills_mcps.sh` is the sole
  installer for additional bundles); `[agents] enabled = false`
  (replaces the deprecated `multi_agent`); the catalog fixed —
  `input_modalities` (glm text-only: the 400 reproduced in codex,
  then fixed; deepseek vision verified), `default_reasoning_level` +
  `model_reasoning_effort = "high"`, dead ModelInfo fields removed;
  validator per-tool-optional bundle semantics (H2/H3/H4/H7).
- **3c Claude Code**: 2.1.347 + `DISABLE_AUTOUPDATER=1`; anchor
  `sonnet-5-5[1m]`; `ANTHROPIC_AUTH_TOKEN`; the retired-anchor key
  cleaned from the merge. **Prompt caching enabled via the native
  `/v1/messages` passthrough** (`custom_openai/` +
  `supported_endpoints` + `cache_control_ttl`) — a council-reviewed
  falsification of the earlier "caching not possible" claim (MaaS
  honors explicit system-block caching ≥ ~2,048-token prefixes; the
  old `anthropic/` SDK transform stripped the breakpoints); warm
  requests ~5× cheaper, live-verified. The `/model` picker cleaned
  (`availableModels` allowlist + `replaceBuiltInOptions` — user
  TUI-verified); auto-mode-disabled documented.
- **3d Pi**: 1.4.0 → 1.10.0 (six minors of LiteLLM fixes); capability
  declarations in models.json (`input` from VISION_MODELS +
  `reasoning` from REASONING_MODELS, generated by 03d); 03d now
  writes settings.json (`defaultModel` + `defaultThinkingLevel:
  "high"` — pi's `medium` default 400s on MaaS) and the per-model
  `cost` block (USD per million tokens per the pi schema).
- **Council doc review**: the codex update-lock TOML bug fixed
  (`check_for_update_on_startup` was misplaced after the provider
  header — silently not enforced); the official effort mapping
  corrected everywhere (glm low = lightweight / high = enhanced /
  max = deep, default max — the 1a-era mapping was wrong); `high`
  kept as the deliberate documented deviation from MaaS's `max`
  default.
- **User directives**: lean-all (no tool carries external MCP servers
  or additional skills by default — a component's own bundled
  defaults remain: slim's ~11 skills + explorer MCPs, codex's bundled
  skills); updates locked to the stack (opencode `update: "disable"`,
  slim `autoUpdate: false`, codex `check_for_update_on_startup =
  false`, claude `DISABLE_AUTOUPDATER=1`, pi manual-only — `update.sh`
  is the only update path); TOOLS.md standardized (dimension tables
  per tool for cross-tool comparison).

## [2.3.0] - 2026-12-15

### Stage 2 — Observability (pre-merge component review)

All three phases gated and approved; dossiers in `docs/review/archive/stage-2/`.

- **2a Prometheus**: bumped v3.16.0 → **v3.17.0** (three security
  fixes: Go CVE-2026-111943, x/net CVE-2026-78661/97045, a `/graph`
  open redirect); removed the unused `--web.enable-lifecycle` flag
  (it exposed `/-/quit` on the unauthenticated localhost port —
  `POST /-/reload` now 403s); recording rules designed and rejected
  with documented reasoning (the `$window` variable makes fixed-window
  rules unusable; trivial load at this scale).
- **2b Grafana dashboard audit** (user-requested calculation review):
  every panel's expression checked against v1.113.2 metric semantics
  (source + docs) with live spot-checks. Fixes: the health-check
  exclusion standardized across 22 expressions (RPS/RPM were ~13%
  inflated by probe traffic; spend carried phantom probe spend; the
  six P95 latency panels were biased down by fast probes);
  "Cache hit ratio" repurposed from the unused response-cache layer
  (~0%, misleading) to the **provider prompt-cache ratio** (91.9%
  glm / 78.5% deepseek — the layer that actually fires); the
  duplicate cache panel and a proposed lifecycle row removed on
  user send-backs. Grafana 13.3.1 → **13.4.0** (CVE-2026-88965).
  Noted: health probes rarely trip the Anthropic endpoint's 81111
  protection (4/24h; real traffic unaffected); an image-to-text-model
  400 diagnosed (correct behavior, all config layers right) and
  deferred to 3a.
- **2c Exploration UX**: ad-hoc filter variable (interactive per-label
  filtering of every panel); REFERENCE "Exploring metrics" section
  (metric-family table, query cookbook, Explore workflow); second
  per-tool dashboard deferred.

Validation baseline: 169/0/1 out of 170 (`--skip-codex`).

## [2.2.0] - 2026-12-14

### Stage 1 — LiteLLM + data layer (pre-merge component review)

All seven phases gated and approved; dossiers in `docs/review/archive/stage-1/`.

- **1a Deployments & values**: empirically verified Huawei's rate-limit
  scope (per account per model — NOT per key; a 4 QPS burst cap; sticky
  81111 stability protection) and simplified to a single MaaS key: 2
  deployments per model (one per format), each declaring the full
  account pool with documented shared-pool semantics. `max_tokens` =
  max-output semantics (Pi output byte-identical),
  `supports_assistant_prefill` for deepseek, Responses-API bridge
  comment fixed, and a pricing-drift detector in 05 (models.sh vs the
  running container's cost map — negative-tested).
- **1b Load balancing**: switched to simple-shuffle (the upstream is the
  rate-limit enforcer); removed `RateLimitErrorAllowedFails` (it
  bypassed LiteLLM's lone-deployment protection and turned bursts into
  60s full-model outages — empirically shown); cooldown 60→5, router
  retries 6→2. The same 8-concurrent burst that produced 4×429 + a 60s
  outage now yields 8×200 with zero client-visible errors.
- **1c Admin UI**: `model_info.logo_url` (Huawei logo) on all 4
  deployments — the supported per-model icon override; the Anthropic
  icon on the claude-* rows is gone (vision-verified). Prefix-derived
  provider text accepted + documented; the forced change-password gate
  on first admin login documented.
- **1d PostgreSQL & data lifecycle**: `model_map_information` excluded
  from spend-log metadata (was ~9.6 KB/row — the 2.6 GB driver),
  retention 30d + cleanup cron 04:00 UTC, health-check retention 7d,
  error logs out of the DB, postgres pinned 16.16-alpine3.25 (17/18
  unsupported by the bundled Prisma). One-time reclaim: DB
  2628→485 MB (−81%); 4.9 GB pre-upgrade dump deleted.
- **1e Redis**: not added — the canonical single-worker exemption;
  trigger conditions documented; response caching ruled out (useless
  for agentic traffic; semantic mode documented as actively harmful).
- **1f Features**: hardening bundle (`trusted_proxy_ranges: []`,
  `json_logs`, `LITELLM_LOG=ERROR`, `LITELLM_MODE=PRODUCTION`);
  alerting skipped with a how-to-add-later recipe; Rust fast-path,
  batch writes, and the deprecations check skipped with documented
  reasoning.
- **1g Version**: LiteLLM v1.113.1 → v1.113.2 (no-action patch; the
  drift detector re-proved the catalog against the new image).

Validation baseline: 169/0/1 out of 170 (`--skip-codex`; codex absent —
the 3c decision). Note: the Admin UI password was rotated during 1c
evidence capture (the UI forces a change on first admin login); the
`.env` record was updated to match.

## [2.1.2] - 2026-12-11

### Added — pre-merge component review plan

- `docs/review/plan.md`: master plan for the gated pre-merge review — 18
  phases across 4 stages (LiteLLM + data layer, observability, coding
  tools, scripts end-to-end), each phase a committed dossier with per-item
  user gates, plus the fold-in mapping for known follow-ups, a pin
  snapshot baseline, and the gate log recording every decision.
- Structural decisions recorded: committed dossiers, per-item gates,
  commit-per-phase / bump-per-stage git policy. The merge to `main` stays
  held until all stage gates pass.

## [2.1.1] - 2026-12-11

### Fixed — oracle review round (P3 + P4 gates) and docs sync

- **update.sh:** the slim update path was doubly broken — it still passed
  slim 3.0.8's removed installer flags (`--companion=no
  --background-subagents=yes`, which hard-fail the install) and its floor
  guard misparsed `opencode v2.5.1` as `opencodev2.5.1` (never passing);
  the opencode version row showed a perpetual "update available" for the
  same reason. All three now extract the semver (`grep -oE`) like 03a.
  Also removed the stale plugin-pin sed on the (pin-less) opencode.json
  template, and the curl update path now exports `~/.opencode/bin` before
  re-running 03a.
- **02_litellm.sh / 05_validate.sh:** fail fast when
  `HUAWEI_MAAS_API_BASE` / `HUAWEI_MAAS_ANTHROPIC_API_BASE` are unset (the
  config references them via `os.environ/`; the key pre-flight's fallback
  previously masked the gap) + two new A1 checks for the same.
- **keys.sh:** the collision-path delete is now exit-code checked (a failed
  delete retries instead of losing the self-heal), and the final mint
  failure logs a truncated response instead of a generic hint; the
  unreachable `Response:` line no longer risks printing a minted key.
- **uninstall.sh:** restored a prompted `~/.bun` removal (the pipeline
  still installs bun for slim's `bunx`; the footprint summary is honest
  again).
- **03a_opencode.sh:** uses `version_ge` from common.sh (was a local
  duplicate), the migration jq guards a non-object `.mcp.servers` instead
  of silently dropping legacy entries, and a dead dry-run branch is gone.
- **Docs synced to the v2 + MaaS-native reality** (+188 lines across
  INSTALLATION/REFERENCE/SKILL/README): v2 install channel and floor,
  slim 3.0.8, the v2 config shape (`agents.disabled`, `permissions` array,
  `websearch.provider: tinyfish`, `mcp.servers`), native `huawei_maas/`
  upstreams with the corrected cache-read pricing, config.yaml 644
  rationale, no custom entrypoint, restart-after-key-rotation note, and
  the v2 uninstall footprint. SKILL.md links now say "in the repo root"
  (the installed copy is standalone).

## [2.1.0] - 2026-12-11

### Changed — native Huawei MaaS provider + LiteLLM v1.113.1

- **OpenAI-format deployments now use LiteLLM's native `huawei_maas/<model>`
  upstream** (openai_like registry provider, landed upstream in v1.112.0).
  Client-facing model names are unchanged (glm-5.3,
  deepseek-v4.1-flash-1017) — zero tool-config churn. LiteLLM's built-in
  cost map supplies pricing, context limits, capability flags, and
  deepseek's off-peak schedule; no model_info is emitted for these
  deployments. Verified live: the gateway resolves
  huawei_maas/deepseek-v4.1-flash-1017 with cache-read 6e-9, max output
  384000, and the native off-peak window active.
- **Anthropic-format (claude-\*) deployments keep the `anthropic/`
  passthrough** (Claude Code fidelity) with **corrected manual pricing**:
  deepseek cache-read 3e-8 → 6e-9 (peak) and off-peak cache 1.5e-8 → 3e-9,
  matching Huawei's price sheet and LiteLLM's native rows — fixes a 5×
  cache-read overcharge in spend tracking.
- **LiteLLM v1.109.4 → v1.113.1** (staged: Postgres dump backup taken;
  startup verified — the Rust-only router accepts usage-based-routing-v2).
- **Custom entrypoint.sh removed** — its health-probe sed has been a no-op
  since LiteLLM v1.97.0, and v1.113.1's image moved the real entrypoint
  (`/app/docker-entrypoint.sh`); the image's own entrypoint now runs
  directly.
- **config.yaml permissions 600 → 644**: v1.111+ images run as non-root UID
  65532, which must read the mounted config; the file holds no secrets
  (all credentials use `os.environ/` indirection, injected via env_file).
- **05_validate Section A**: model_info-derived counts now expect
  Anthropic-only deployments; new checks assert the native huawei_maas
  upstream count and that manual model_info is confined to the Anthropic
  side.
- **Verified end-to-end**: all four tool virtual keys tested through the
  new configuration — opencode (`/v1/chat/completions`), codex
  (`/v1/responses` via the chat-completions bridge), claude
  (`/v1/messages` Anthropic passthrough), pi (`/v1/chat/completions`) —
  with spend attributed correctly per key alias.

## [2.0.0] - 2026-12-11

### Changed — OpenCode v2 migration (breaking)

The gateway now installs and configures **OpenCode v2** (the `@opencode/cli`
line, via `https://opencode.ai/v2/install`) with **oh-my-opencode-slim 3.0.8**.
Existing v1 installs upgrade in place by re-running `scripts/03a_opencode.sh`:
version-comparing gates upgrade the binary when below the 2.3.0 floor and
reinstall the plugin when its `$schema` version is older; the v1 `.mcp` config
block is migrated to `mcp.servers` in the same run. Verified end-to-end:
sandbox fresh install and a live v1.19.4 → v2.5.1 upgrade, both green through
the full validation suite.

- **opencode.json.template → native v2 schema**: `agents.<id>.disabled`,
  ordered `permissions` array, `websearch.provider: "tinyfish"` (zero-key
  search — v2 removed the `OPENCODE_ENABLE_EXA` mechanism), no `lsp` (v2
  dropped language servers), and no plugin pin — slim's installer owns the
  `plugins` entry. Provider blocks unchanged (v2 normalizes them).
- **03a_opencode.sh**: v2 install channel; version-comparing gates (binary
  floor + slim `$schema` compare); new slim install markers
  (`~/.cache/opencode/npm/…`); dropped slim's removed flags; strips the
  obsolete `OPENCODE_ENABLE_EXA` / `OPENCODE_EXPERIMENTAL_BACKGROUND_SUBAGENTS`
  exports from `~/.bashrc`; preserves `.plugins` and migrates legacy `.mcp`
  → `mcp.servers` on config rewrites.
- **mcp.sh**: opencode registrations write `.mcp.servers.<name>` =
  `{type:"local", command, disabled:false}` — the v1 flat-`.mcp` verify
  false-positive is gone.
- **update.sh**: opencode version source = npm `@opencode/cli` (the old
  github `sst/opencode` check returned the v1 line); opencode updates re-run
  03a; slim updates refuse below the opencode floor unless opencode updates
  in the same run; opencode-before-slim ordering.
- **uninstall.sh**: removes the v2 footprint (cli.json, service.json,
  `~/.cache/opencode`, `~/.local/share/opencode`, `~/.local/state/opencode`)
  alongside the v1-era files; dropped a dead `.bun` teardown branch.
- **05_validate.sh**: Section B asserts the v2 shapes (plugins entry,
  agents.disabled, permissions, websearch provider, mcp.servers node
  extraction in H1) plus an opencode floor check; removed the obsolete
  background-subagents env check; recounted skip/fail literals.
- **keys.sh**: collision-aware key minting — LiteLLM enforces unique key
  aliases, so minting over an existing alias now deletes the old key and
  retries instead of failing after 3 attempts (also self-heals configs
  holding a deleted key on the next 03a run).
- **versions.sh**: `OPENCODE_MIN_VERSION="2.3.0"` (slim's engines floor);
  rea-agents 6.10.1 (writes the v2 `mcp.servers` registration shape).

### Breaking / operational notes

- OpenCode 1.x sessions keep running until restarted; start new sessions on
  v2 after the 03a re-run.
- Replacing a virtual key while an opencode session is running invalidates
  that session's subagent spawns — restart opencode after key rotation.
- The zero-key EXA websearch is gone (upstream removal); tinyfish replaces
  it keylessly. A search-provider key (EXA/TAVILY/etc.) can be added later
  via environment variables.
- Docs sync (INSTALLATION/REFERENCE/SKILL opencode sections) follows in the
  docs pass.

## [1.37.0] - 2026-11-27

### Changed — debloat pass: single-source docs, configs, and version pins

First pass of the `opencode-v2` line (OpenCode v2 migration follows in the
next passes; this pass is v2-independent cleanup + component updates).

- **Docs consolidated to one canonical location per topic** (−126 lines):
  upgrade/update-tools/uninstall/backup procedures → INSTALLATION.md;
  scripts/endpoints/env-vars/remote-access tables → REFERENCE.md; README.md
  and SKILL.md now carry short summaries + precise cross-links. Removed a
  stale v1.35.0 renumbering note.
- **Duplicate config templates deleted:** `configs/litellm/config.yaml.template`
  (02_litellm.sh emits the real config inline from models.sh; the template's
  only consumer was a warn-only drift check, also removed from 05_validate)
  and `configs/claude-code/.env.template` (reference-only; no script reads
  it — 03c builds settings.json inline).
- **02_litellm.sh:** config.yaml is now compare-before-write (no more
  identical `.bak.*` churn on no-op re-runs; mirrors 03a's pattern) and no
  longer emits the deprecated no-op `set_verbose: False`.
- **05_validate.sh:** extracted `check_perms_600` / `check_binary_installed`
  helpers (behavior-preserving 1:1 replacement of 5 perms blocks and 4
  binary checks); adopted the shared version getters.
- **versions.sh:** new `slim_version()` and `compose_image_tag()` getters —
  SLIM_VERSION is now parsed in one place (was 4) and compose image tags in
  one place (was 3); adopted by 02_litellm.sh, 05_validate.sh, update.sh.
  `@drawio/mcp` pin 1.12.0 → 1.13.1 (description-only upstream delta).
  rea-agents intentionally held at 6.9.0 until the OpenCode v2 migration
  (6.10.x writes the v2 `mcp.servers` registration shape).
- **03a_opencode.sh:** the plugin pin inside `opencode.json.template` is now
  substituted from `SLIM_VERSION` at write time — one writer, no drift
  (previously the template carried an independent hardcoded pin).
- **configs/.env.template:** removed the dead
  `OPENCODE_EXPERIMENTAL_BACKGROUND_SUBAGENTS` block (idempotency verified:
  generated `.env` byte-identical before/after).
- **docker-compose.yml:** LiteLLM v1.109.1 → v1.109.4 (same-minor security
  patch: `/key/info` userless-key authz fix + MCP-gateway DCR opt-in
  hardening; no breaking changes).
- **Grafana:** the cache-hit-ratio panel migrated off the deprecated
  `litellm_requests_metric_total` to `litellm_proxy_total_requests_metric_total`
  (label `model` → `requested_model`, with a `label_replace` bridge for the
  cache-misses numerator and internal-health-check traffic excluded from
  both sides; verified against live Prometheus).

## [1.36.4] - 2026-11-23

### Fixed — install-pipeline output cosmetics

- **04_skills_mcps.sh:** the bundle-scope lines printed literal `\033[32m`
  escape text instead of colors — `printf %s` does not interpret escapes in
  arguments (only in the format string), so the `C_*`-wrapped yes/no values
  rendered raw. Now uses `%b`. Verified under a pseudo-tty: zero literal
  escapes, real ANSI colors.
- **bootstrap.sh:** same escape bug on the two `Agent bundles:`
  scope lines (`--no-bundles` path) — same `%b` fix.
- **04_skills_mcps.sh / 03d_pi.sh:** the Node requirement line stated the
  version twice ("Node.js >= 22.23.4 is required … (need Node >= 22.23.4)")
  — `prereq_ensure_node_mcp` appends the version itself, so the caller
  reasons no longer repeat it.

## [1.36.3] - 2026-11-23

### Added — no-data-loss recovery for the DB-auth desync

- **02_litellm.sh / REFERENCE.md:** the `password authentication failed`
  recovery output now leads with the in-place fix — `docker exec
  litellm_pg_db psql -U llmproxy -d litellm -c "ALTER USER llmproxy WITH
  PASSWORD '<DB_PASSWORD from .env>';"` — verified against the official
  postgres:16-alpine image (unix-socket auth inside the container is
  trusted, so no old password is needed). Aligns the database with the
  current `.env` value without losing virtual keys or usage history;
  restore-old-value and volume-reinitialize remain as alternatives.

## [1.36.2] - 2026-11-23

### Fixed — update-path bugs (old stack → one-liner update → container never healthy)

Reproduced end-to-end (v1.35.0 stack on a fresh volume → one-liner update):
the plain path upgrades cleanly; the failure below is the DB-auth desync
path, confirmed by reproduction (`password authentication failed for user
"llmproxy"` crash-retry loop, never healthy).

- **01_env.sh:** an existing `.env` with any missing secret silently
  regenerated ALL of them — including `DB_PASSWORD`. Against an existing
  postgres volume (which keeps its first-init password) the rotated
  `DB_PASSWORD` can never authenticate, leaving LiteLLM permanently
  unhealthy after an update, with only a one-line "regenerating" warning.
  Now each secret is preserved-or-regenerated individually (the warning
  names what was regenerated), and a missing `DB_PASSWORD` with an existing
  `litellm_postgres_data` volume is a hard error with recovery steps
  instead of a silent rotation.
- **01_env.sh:** `--force` no longer rotates `DB_PASSWORD` when the
  postgres volume exists (kept with a warning — a rotated password could
  never authenticate against the volume).
- **02_litellm.sh:** the health gate now waits up to 180s (was 90s —
  big-version upgrades run prisma migrations that can outpace a short wait
  on slow disks) and fails fast with the container's log tail plus recovery
  steps when it detects a DB auth failure or a crash-looping container,
  instead of burning the whole budget and printing only "Check: docker
  compose logs". On success it notes the `docker ps` health badge may lag
  up to ~70s (start_period 40s + interval 30s) — the HTTP check is
  authoritative.
- **02_litellm.sh:** skips the config-reload `docker compose restart` when
  `up -d` just recreated the LiteLLM container (image or compose change) —
  the recreated container already reads the new config; the extra restart
  only added downtime and could interrupt startup migrations. The restart
  still fires when only the bind-mounted config changed.
- **Docs:** INSTALLATION 01_env/02_litellm sections and the idempotency
  notes updated to the new behavior; REFERENCE Repair table gains the
  `password authentication failed` row with the recovery steps.

## [1.36.1] - 2026-11-18

### Fixed — Claude Code recognizes the gateway's claude-* model IDs

- **03c_claude_code.sh:** the settings block now makes Claude Code
  *recognize* the proxy's Anthropic-format models instead of treating them as
  unknown `claude-*` IDs (per-session "doesn't recognize the model" warnings,
  `[claude-code:unrecognized_model]` diagnostics, and — on some
  versions/surfaces — hard refusals, the reported bug). Claude Code only
  recognizes IDs it knows or that appear as `modelOverrides` values, so 03c
  anchors each gateway ID to a `[1m]`-suffixed known Anthropic ID
  (`claude-sonnet-4-5[1m]` → `claude-glm-5.3`, `claude-haiku-4-5[1m]` →
  `claude-deepseek-v4.1-flash-1017`); requests always carry the gateway's
  model IDs — the anchors only feed Claude Code's client-side metadata
  (context window, capability defaults), matching the models' real 1M-token
  windows. Also adds `modelPicker` rows so `/model` lists the gateway models
  under their own labels, `ANTHROPIC_DEFAULT_OPUS/SONNET/HAIKU_MODEL` alias
  vars so `/model opus|sonnet|haiku` and fast mode route to the gateway
  models, and `CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY=1` so the picker
  lists every `claude-*` model from the proxy. Verified end-to-end on
  Claude Code 2.1.326: zero warnings on `claude -p`, `--model`, and the
  alias paths. Requires Claude Code v2.1.200+ for override resolution;
  older versions keep working with the unrecognized-model warnings.
- **03c_claude_code.sh:** merge hardening — the existing settings file is
  read via `jq --slurpfile` (an `--argjson` approach would hit the execve
  argument limit on >128KB files; the pre-merge `$(cat)` round-trip is kept
  only for the compare-before-write), non-object
  JSON falls back to backup+overwrite instead of crashing the merge, 600
  perms are enforced even on the unchanged-skip path, and user-added
  `modelPicker` rows / env vars / `modelOverrides` entries survive re-runs
  (our rows first, user rows deduped after).
- **05_validate.sh:** section E3 gains four recognition checks
  (`modelOverrides` values, `modelPicker` rows, alias env vars, discovery
  flag) with the no-config skip tally corrected 4 → 8.
- **Docs:** 03c section (INSTALLATION), Claude Code env table + new Model
  Recognition section (REFERENCE), and the `.env.template` comment block
  updated to the full settings shape.

## [1.36.0] - 2026-11-16

### Changed — non-interactive pipeline, safe pi install, version refresh

- **bootstrap.sh:** the pipeline is now non-interactive end to end — a new
  `run_step` helper dispatches every step (01–05) with `AUTO_YES=true`, so
  bootstrap's own menus (install dir, tool selection, scope confirm) are the
  single interactive surface. Prerequisite installs auto-accept, secrets
  auto-generate, 03x skip optional prompts, and 04 installs the default
  bundles without its menu (opt out via `--no-skill`/`--no-bundles`).
  Standalone runs of the step scripts keep their prompts.
- **bootstrap.sh:** the Huawei MaaS API key is collected before any pipeline
  step runs — precedence `--api-key=`/env var > existing `.env` > validated
  interactive prompt (placeholder values like `change-me`/`your-`/`xxx` are
  rejected up front; the prompt re-prompts on API rejection). Headless runs
  without a key fail fast instead of dying mid-pipeline at step 01.
- **bootstrap.sh:** exit codes are now 0 (complete) / 1 (validation or
  skill-install failure) / 3 (agent-bundle issues without `--strict`) —
  bundle failures are never masked by "✓ Bootstrap complete" anymore.
- **03d_pi.sh:** the pi install is non-interactive-safe in every mode. Node
  ≥ 22.23.4 is ensured first (single repo-wide floor, NodeSource when
  missing), then `npm install -g @earendil-works/pi-coding-agent` is the
  primary path everywhere. The pi.dev installer is only a fallback, run so
  pi can never auto-start: the upstream installer grew a "Start pi now?
  [Y/n]" default-yes prompt that `exec`s the pi TUI, which previously
  hijacked interactive runs mid-bootstrap and — via the old `printf 'y…' |
  script` byte-feed — launched pi inside the pty even in `-y`/CI mode.
  Interactive fallback pipes installer stdout through `tee /dev/tty` (the
  start-pi prompt self-disables when stdout is not a tty); headless fallback
  uses `setsid -w` with no controlling terminal. The byte-feed is gone.
- **helpers/prereqs.sh:** `prereq_ensure_node_mcp` excludes pi-managed Node
  trees (`~/.local/share/pi-node`, absolute `XDG_DATA_HOME/pi-node`, `~/.pi`)
  from resolution — REA/drawio previously installed into pi's versioned Node
  dirs when pi's Node was the only one ≥ the floor, and every registration
  pinned absolute paths that pi updates destroy. New shared
  `npm_install_global` (writable-prefix-or-sudo) replaces the copies in
  03b/03c/04 and is now used by 03d.
- **helpers/keys.sh:** `validate_maas_key` moved here from 01_env.sh (shared
  by bootstrap's key prompt and 01_env).
- **04_skills_mcps.sh:** exit-code contract 0/1/3 (see bootstrap above), and
  a rea version change now forces re-registration for every tool —
  registrations pin the previous binary's absolute path, so skipping setup
  on "already registered" left every agent launching the old version
  (rea 6.9.0's doctor reports these as stale).
- **05_validate.sh:** H7 runs `rea doctor` with the registered node's dir
  prepended to PATH — rea 6.9.0's doctor compares registrations against the
  current shell's node/rea resolution and reported false "stale" verdicts
  from a different PATH.
- **Versions:** LiteLLM v1.109.1, Prometheus v3.16.0, Grafana 13.3.1
  (docker-compose.yml; postgres stays pinned at 16-alpine),
  oh-my-opencode-slim 3.0.7 (03a + both opencode config templates),
  rea-agents 6.9.0 and @drawio/mcp 1.12.0 (`helpers/versions.sh`; the
  vendored drawio skill verified byte-identical to the 1.12.0-era upstream
  tree). Node floor stays 22.23.4.
- **update.sh:** `rea-agents` and `@drawio/mcp` appear as display-only
  "bundle-pin" drift rows (installed vs repo pin; never auto-updatable —
  pins move via repo releases; drift is restored via
  `04_skills_mcps.sh --refresh-only`). `@drawio/mcp` detection falls back to
  the registered entry path (JSONC-tolerant) and system prefixes when
  `npm ls -g` cannot see the install.
- **Docs:** INSTALLATION/REFERENCE/README synced — non-interactive pipeline
  contract, bootstrap exit codes, rewritten 03d section, 04 exit codes,
  pi-managed-Node exclusion wording, slim 3.0.7, update.sh drift rows.

## [1.35.5] - 2026-11-10

### Fixed — LiteLLM UI credential record placement + stale username

- **01_env.sh:** `LITELLM_UI_USERNAME`/`LITELLM_UI_PASSWORD` are now
  first-class `.env` vars written into the Proxy Auth section instead of
  falling through to the "preserved custom variables" tail on every
  re-run (they were unknown to the generator, so each re-run shuffled
  them back to the bottom). Existing values are preserved idempotently;
  fresh installs get the template placeholders; `--force` does not
  regenerate them (the DB-backed account is unaffected by secret
  rotation — a regenerated record would desync from the DB hash).
  Hardened: the pre-write newline guard now covers the UI vars, and
  values containing a double quote are rejected at write time (the
  .env format cannot store them; the sed read would have silently
  truncated them). Upgrade-safe: pre-1.35.5 template comment lines
  left in an existing tail are excluded from the preserved-variables
  carry-through.
- **.env.template:** UI credential slot moved into the Proxy Auth
  section, next to the other LiteLLM auth vars.
- **Live .env:** corrected the stale `LITELLM_UI_USERNAME` record
  (`admin` → `admin@localhost.dev`). LiteLLM's `/v2/login` looks users
  up by email, so the recorded `admin` could never sign in — the
  password itself was correct all along (verified end-to-end: login
  → 200 before and after the stack restart).
- **Docs:** INSTALLATION/SKILL UI-login wording updated — the
  `LITELLM_UI_PASSWORD` record slot is now always present in `.env`
  (Proxy Auth section, placeholder until filled), no longer "optionally
  recorded via the template slot".

## [1.35.4] - 2026-11-10

### Fixed — deferred cosmetic + behavioral residue

- **03d_pi:** `models.json` is now merge-preserved on re-run — only the
  generated `providers.LiteLLM` block is replaced; user-added providers
  and fields survive (mirrors 03a/03b/03c). Non-JSON files still fall
  back to backup + full rewrite.
- **04_skills_mcps:** declining the curl/jq install now soft-fails the
  bundles instead of exiting before the companion skill (which needs
  neither); `--refresh-only` also ensures curl/jq before refreshing
  (previously degraded to a silent no-op with jq missing); explicit
  `--no-skill`/`--no-rea`/`--no-drawio` flags now win over the
  interactive bundle menu; skip messages state the real reason (flag vs
  menu deselection — REA/drawio menu-deselects are no longer silent).
- **03b_codex:** block extraction normalized to the same canonical
  single-blank-line form `mcp_register_codex` emits — the first re-run
  after an append no longer rewrites the file once for blank-line churn.
- **update.sh:** trailing validation is scoped to installed tools
  (auto `--skip-*` for missing binaries) — partial installs no longer
  fail checks for tools that were never installed.
- **bootstrap:** the "Switch to existing (pull updates)" menu choice now
  actually pulls (`git pull --ff-only`, warn + continue on failure);
  `--help` documents `--tool=`, `--virtual-key=`, and `--dry-run`.
- **05_validate:** the missing-opencode-config `fail_n` count is now
  computed (10, or 12 with the direct Huawei-MaaS provider) so the FAIL
  tally is exact; the H4 fail message carries the install hint; the
  duplicate `H1:` comment label renamed.
- **Docs:** AGENTS.md list alignment; INSTALLATION UI-password wording
  ("set once via /user/update"), helpers-table grafana_shots.py
  exception, "installs (default-on; interactive runs confirm)"
  qualifications; REFERENCE skill-dirs row clarifies REA skill scopes
  (claude personal dir vs shared `~/.agents`); README wording qualified.

## [1.35.3] - 2026-11-10

### Fixed — end-to-end council audit (second round)

- **Dry-run contract:** `bootstrap.sh --dry-run` no longer runs a real
  uninstall + `rm -rf` + re-clone when an existing install is found at a
  custom install directory (the fresh-install menu choice is now guarded;
  dry-run previews the existing install as-is).
- `uninstall.sh`: the per-tool path now re-removes pi's `mcp.json.bak.*`
  after the bundle-unregister pass (which creates a fresh backup during
  the uninstall); codex `model_catalog.json.bak.*` backups are now
  removed; the shared `~/.agents/skills/reverse-engineer-anything` dir is
  explicitly removed in the all-agents branch (previously only via
  `rea uninstall`, which orphans if the binary is gone).
- `mcp_unregister_codex` now also removes plain `[mcp_servers.<name>]`
  tables (REA's registration shape), not just sentinel blocks —
  `--bundles --tool=codex` actually removes the REA registration.
- `03b_codex.sh` merge-preserve no longer drops a second adjacent plain
  `[mcp_servers.*]` table on re-run.
- `02_litellm.sh --dry-run` no longer exits 1 on placeholder MaaS keys —
  key presence checks are dry-run-gated (the API probe already was).
- `update.sh` now exits 1 when any component update failed (previously
  exit 0 with only a warning).
- **Docs (v1.34.0 debt):** INSTALLATION's Services table no longer says
  the Admin UI takes the master key (it uses the DB-backed admin
  account); the `LITELLM_UI_USERNAME`/`LITELLM_UI_PASSWORD` flow is now
  documented truthfully as manual (`/user/update`, optionally recorded
  in `.env` — no script generates them; corrects the 1.34.0 phrasing);
  REFERENCE's config structure + settings table now include
  `disable_env_credential_login`; runtime-removal wording aligned with
  the prompt-gated behavior; the key-rotation note now says to update
  `_0..N` as well; README marks PostgreSQL's port as internal/not
  published; two INSTALLATION claims qualified (prereq mapping prints in
  interactive mode only; a full dry-run preview needs an existing clone).

## [1.35.2] - 2026-11-05

### Fixed — post-release council audit

- **Security:** `uninstall.sh` now removes the credential-bearing config
  backups created by MCP writes (`opencode.json.bak.*`,
  `config.toml.bak.*`, `~/.claude.json.bak.*`, `~/.pi/agent/mcp.json.bak.*`)
  — in the per-tool removal sections and after the `--bundles` pass.
  REFERENCE's "all `*.bak.*` are removed" claim is now true.
- `uninstall.sh --bundles` combined with `--docker`/`--repo`/`--all` is
  rejected with an explicit error instead of silently ignoring those
  flags.
- `bootstrap.sh`: standalone (pre-clone) `is_interactive` now uses the
  hardened `/dev/tty` openability probe — headless `curl | bash` no
  longer takes interactive branches; added `--help`/`-h` (exit 0).
- `04_skills_mcps.sh`: ensures curl + jq when bundles run (standalone
  runs now work on bare hosts); pressing Enter at the all-disabled
  `[none]` menu prompt no longer logs a spurious warning;
  `--refresh-only` no longer reports "up to date" for agents that never
  had the companion skill.
- `05_validate.sh` H1: the PATH-node fallback warns instead of failing
  when no MCP registration exists (registration-derived node paths keep
  the hard version gate).
- Removed dead `skill_install_all`/`skill_uninstall_all` helpers;
  `uninstall.sh --help` no longer leaks a `set -euo pipefail` line.
- **Docs:** INSTALLATION flag tables gained `--no-bundles`,
  `--skip-bundles`, and `--bundles` rows; the `--no-skill` row corrected
  (step 04, bundles still offered); helpers "Used by" columns corrected
  (prereqs 01–05; models 04→05; skills/mcp +05; grafana_shots.py row
  added); README pipeline order updated (skill + bundles before
  validation); REFERENCE uninstall artifact table now covers bundle
  artifacts and documents the global-cleanup gating (global `rea`/npm
  packages removed only when all agents are removed); AGENTS.md's
  lingering `04_validate.sh` mentions updated; SKILL.md flag lists
  completed; step 04 marked `partial` in the pipeline table (always
  dispatched, bundles declinable).

## [1.35.0] - 2026-11-04

### Changed — pipeline renumbered

- **`04_validate.sh` is now `05_validate.sh`; `05_skill.sh` became
  `04_skills_mcps.sh`** and now runs **before** validation, so skills and
  MCP registrations are validated too (new section H). Update any
  muscle-memory commands.

### Added — agent tool bundles (default-on, optional)

- **`04_skills_mcps.sh`** installs the companion skill plus two bundles
  into every detected coding agent (opencode, codex, claude-code, pi),
  with an interactive menu (all default-on) and soft-fail semantics:
  - **REA** (`rea-agents` 6.8.0) — reverse-engineering MCP + skill,
    registered per tool via `rea setup`; analysis runs locally; optional
    engines (Ghidra/IDA/JADX/Kuna) are never installed and only warn.
  - **drawio** (`@drawio/mcp` 1.10.1) — diagramming MCP registered with
    absolute Node + entry-script paths (immune to PATH shadowing) plus a
    vendored skill (`skills/drawio/`, byte-identical upstream copy with
    provenance + egress audit in UPSTREAM.md).
  - Node ≥22.23.4 is ensured via NodeSource when either bundle runs;
    pi's bundled Node is never touched. Bundle failures warn and exit 0
    (`--strict` makes them non-zero); the companion skill keeps its
    hard-fail behavior.
  - Flags: `--yes`, `--dry-run`, `--no-skill`, `--no-rea`, `--no-drawio`,
    `--refresh-only` (refresh only already-registered bundles — used by
    update.sh), `--strict`, `--skip-<tool>`. Bootstrap gains
    `--no-bundles`; `--no-skill` now means "skip companion skill only".
- **`05_validate.sh` section H** — Node version used by MCP registrations
  (read from the registration itself, not PATH), REA + drawio
  registrations and skills per tool, companion skill presence, config
  permissions, TOML parse, and `rea doctor` (our clients' registrations;
  engines warn-only). Absent bundles warn; installed-but-broken fail.
  New `--skip-bundles` flag.
- **MCP config preservation** — `03a_opencode.sh` and `03b_codex.sh` now
  merge-preserve existing MCP entries (`.mcp` / `[mcp_servers.*]`) when
  regenerating configs, so re-runs no longer wipe registrations.
- **Local-only contract** — the only data destination is the model via
  the LiteLLM proxy; the hosted `mcp.draw.io` App Server is excluded.
  Verified egress paths (drawio URL-fragment viewer, shape-search query
  terms, npm/NodeSource package downloads) are documented in
  REFERENCE.md's data-flow audit table.
- **Hardened `is_interactive`** — verifies `/dev/tty` can be opened, not
  just that the device node exists, so headless hosts (cron, CI) no
  longer leak prompt errors before falling back to defaults.
- Uninstall removes bundle artifacts per tool (`uninstall.sh --bundles`),
  runs `rea uninstall` only for full removals, and update.sh refreshes
  bundles via `--refresh-only`.

## [1.34.0] - 2026-10-31

### Changed

- **MaaS key rotation + reduction to 3 keys** — all 5 previous keys
  replaced with 3 fresh keys (rotated after the v1.33.2 security audit
  found key 0 exposed in world-readable validation logs); deployments
  20 → 12 (2 models × 3 keys × 2 formats). Pooled capacity: 300 RPM /
  6M TPM per model.
- **LiteLLM Admin UI login hardened** — env-credential login disabled
  (`disable_env_credential_login: true` in 02_litellm.sh's generated
  config and the reference template): the master key can no longer sign
  in to the UI. Sign-in is via a DB-backed admin account
  (admin@localhost.dev; password generated once, stored in .env as
  LITELLM_UI_PASSWORD, hashed in the DB). Verified: master-key UI login
  → 401, DB-account login → 200, API bearer auth unaffected, and the
  startup "environment-credential login is enabled" warning is gone.
  The unused setup invitation was deleted from the DB.
- **Grafana dashboard v27** — pooled-ceiling descriptions and panel
  thresholds recalibrated for 3 keys and 2 models (RPM: 600 total,
  yellow 420 / red 600 — the previous panel thresholds still carried
  4-model-era 1400/2000 values that disagreed with their own
  description; TPM sparkline: 12M total, yellow 8.4M / red 12M).
- **Docs** — UI login instructions updated across SKILL/REFERENCE/
  INSTALLATION; `LITELLM_UI_USERNAME`/`LITELLM_UI_PASSWORD` documented
  in .env.template and both env-var tables.

## [1.33.2] - 2026-10-31

### Fixed

- **Security: 04_validate.sh no longer leaks secrets to stdout** — the
  `jqc` helper passed matched JSON values through (check_jq's if-gates
  consume only the exit code), so the B3 provider checks printed the
  opencode provider blocks — including the raw Huawei MaaS key and the
  opencode virtual key — into every validation log. `jqc` is now
  exit-code-only with stdout suppressed. Found in the key-exposure
  security audit; 14 accumulated world-readable validation logs
  containing key material were shredded, along with stale 644-perm
  config backups and audit scan artifacts. All remaining key-bearing
  files verified 600 root-only. Git history verified clean (686
  commits, zero committed secrets; .env never committed).

## [1.33.1] - 2026-10-28

### Fixed

- **Docs: Council section corrected** (REFERENCE.md) — the dedicated
  Council section still described the old all-glm-5.3 council; gamma
  is deepseek-v4.1-flash-1017 (now consistent with the preset table,
  the slim template, and validation).
- **Docs: deployment math corrected** — "4 models × N keys × 2 formats
  = 8N" → "2 models × N keys × 2 formats = 4N" (REFERENCE.md,
  INSTALLATION.md); "All 4 models" → "Both models" in the Codex and
  Claude model-selection sections; dual-format wording now says 2N
  deployments per model and four tools.
- **Docs: model-chains bullet reworded** — notes the plugin supports
  chains but our config uses single-model assignments.
- **04_validate.sh** — B4 fail_n count corrected 30 → 29 (one check in
  the block is warn-only).
- **AGENTS.md** — project structure list now includes update.sh,
  uninstall.sh, and install-skill.sh.
- **SKILL.md** — key-count sed example writes the quoted form matching
  the existing .env style.
- Confirmed during re-validation: upstream MaaS now enforces the 2M
  TPM per-key limit (matching the 1.33.0 catalog correction; observed
  directly in a 429 error message).

## [1.33.0] - 2026-10-28

### Changed

- **Catalog reduced to 2 models** — glm-5.3 (reasoning core) and
  deepseek-v4.1-flash-1017 (recon/vision/economy). glm-5.2 and glm-5.1
  removed from the catalog, all config templates, the Grafana dashboard
  (v26 — dead-model color overrides removed, pooled-RPM ceiling
  recalibrated to 2 models), validation assertions, and docs.
  Deployments: 40 → 20 (2 models × 5 keys × 2 formats).
- **Preset restructure (LiteLLM-Default, mirrored as
  Huawei-MaaS-Default)** — orchestrator + oracle: glm-5.3; all other
  agents (council, librarian, explorer, designer, fixer, observer):
  deepseek-v4.1-flash-1017. Council Mode seats: alpha + beta = glm-5.3,
  gamma = deepseek-v4.1-flash-1017. Single-model assignments — fallback
  chains removed entirely (client-side fallback was already disabled,
  so runtime behavior of primaries is unchanged). The Balanced presets
  (LiteLLM-Balanced, Huawei-MaaS-Balanced) are deleted — their glm-5.1
  core is gone from the catalog.
- **Small/fast models** — opencode `small_model` and Claude Code
  `ANTHROPIC_SMALL_FAST_MODEL` moved from glm-5.1 to
  deepseek-v4.1-flash-1017 / claude-deepseek-v4.1-flash-1017.
- **TPM corrected to the official MaaS limit** — per-key TPM raised
  1,000,000 → 2,000,000 for both models per the official model list
  (support.huaweicloud.com/model-list-maas); pooled capacity is now
  10M TPM per model. Pricing verified against the official price page —
  all rates matched exactly. Note: an upstream 1M TPM enforcement was
  observed in October; the 429 graceful-degradation path covers any
  residual mismatch.
- Validation smoke models moved from glm-5.1 to deepseek-v4.1-flash-1017
  (B5/D4/E4/F4 and the 03a-03d key-validation probes); B4 preset
  assertions rewritten for the new structure (25 assertions including
  negative checks for the removed presets and fallback chains).

## [1.32.1] - 2026-10-28

### Changed

- **Component refresh** — all eight updatable components bumped, each
  gated by scoped validation plus a final full run (176/177; the single
  warning is the known health-probe false-positive — background probes
  429 themselves against MaaS's 4 rps per-key limit):
  - LiteLLM 1.106.0 → 1.106.4
  - Grafana 13.2.4 → 13.3.0 (minor; dashboard v25 re-provisioned and
    verified — 44 panels, datasource intact)
  - Prometheus 3.15.0 → 3.15.1
  - opencode 1.19.3 → 1.19.4
  - oh-my-opencode-slim 3.0.5 → 3.0.6 (pins bumped across 03a, both
    opencode templates, and docs)
  - Codex CLI 0.163.0 → 0.164.0 (model pin `glm-5.3` intact)
  - Claude Code 2.1.304 → 2.1.311
  - Pi agent 1.3.0 → 1.4.0 (via `pi update --self` — first use of the
    managed-install update path fixed in 1.31.1)

## [1.32.0] - 2026-10-28

### Changed

- **deepseek-v4.1-flash → deepseek-v4.1-flash-1017** — natural evolution
  of the flash model on Huawei MaaS (verified live: listed on MaaS and
  responds to inference; same limits, pricing, off-peak window, and
  vision capability). Renamed across the model catalog (models.sh
  MODELS / OFF_PEAK_PRICING / VISION_MODELS), all config templates
  (LiteLLM, opencode ×2 providers, slim presets, codex catalog), the
  Grafana dashboard model selector (dashboard version 24 → 25), seven
  04_validate.sh preset assertions, and all docs. LiteLLM config
  regenerated (40 deployments) and tool configs re-applied; full
  validation passed with the new model responding through the proxy.
  The predecessor remains available on MaaS but is no longer routed.

## [1.31.3] - 2026-10-20

### Fixed

- **SKILL.md: stale-models recovery row generalized** — the row named
  deepseek-v4-pro/deepseek-v4-flash (removed from the catalog on
  2026-09-23, replaced by deepseek-v4.1-flash); it now describes the
  generic scenario (stale models in tool configs after a catalog
  change) so it stays correct across future model replacements. The
  catalog (models.sh) and all live tool configs were already clean —
  this was the last live reference; CHANGELOG history entries
  intentionally retain the old names. Companion skill copies refreshed
  in all four agents via 05_skill.sh.

## [1.31.2] - 2026-10-20

### Fixed

- **Docs: infrastructure-update scope corrected in SKILL.md and
  INSTALLATION.md** — both still claimed LiteLLM/Grafana/Prometheus
  are "pinned, display-only — never auto-updated" (the 1.31.1 fix
  landed only in REFERENCE.md, and both documents contradicted their
  own next paragraphs). Now scoped correctly: active docker-method
  updates for LiteLLM/Grafana/Prometheus; PostgreSQL pinned.
- **SKILL.md: background-orchestration coverage** — added a recovery
  row for the validation-enforced
  `OPENCODE_EXPERIMENTAL_BACKGROUND_SUBAGENTS` bashrc check, documented
  that update.sh's slim/docker methods bump tracked pins and commit,
  and noted that the raw key-minting curl does not rotate (unlike
  keys.sh, which deletes the previous same-alias key).
- **configs/.env.template** — reference entry for
  `OPENCODE_EXPERIMENTAL_BACKGROUND_SUBAGENTS` alongside
  `OPENCODE_ENABLE_EXA` (same persistence mechanism).
- **"slim.json.template" shorthand replaced with the real path**
  (`configs/opencode/oh-my-opencode-slim.json.template`) in
  INSTALLATION.md, REFERENCE.md, and models.sh.
- **common.sh** — run_filtered usage comment matches the current slim
  installer flags.

Companion skill copies in all four agents (~/.config/opencode,
~/.codex, ~/.pi/agent, ~/.claude) refreshed to match via 05_skill.sh.

## [1.31.1] - 2026-10-20

### Fixed

- **update.sh: pi updates on managed installs** — the npm method silently
  no-oped on hosts where the pi.dev-managed install (~/.pi/agent/bin/pi)
  shadows the npm global, while reporting success from the registry
  version. update.sh now detects the managed install (readlink -f under
  ~/.pi/) and routes to `pi update --self` with post-update version
  verification; the npm path reports the npm package version honestly.
- **update.sh: slim installer flags aligned with 03a** — now passes
  `--no-tui --background-subagents=yes` so interactive runs don't rely
  on incidental non-TTY behavior to skip the prompt.
- **bootstrap.sh: PATH refresh includes ~/.pi/agent/bin** — the default
  fresh-install-with-pi flow ended with a false "pi not found"
  validation failure because the managed install's bin dir was missing
  from refresh_path. Stale pi-node/current/bin entry dropped (versioned
  dirs are already handled).
- **uninstall.sh: slim v3 cleanup complete** — removes the 03a §3b
  background-orchestration bashrc line (matching the EXA treatment) and
  tui.jsonc / tui.json.bak* alongside tui.json.
- **03d_pi.sh: skip path surfaces version drift** — "Already installed"
  now prints the current version and hints at update.sh when a newer one
  exists (03d installs; update.sh owns updates).
- **04_validate.sh hardening** — new negative check that v3-removed
  backgroundJobs keys (readContext*) are absent from the live slim
  config; new check that OPENCODE_EXPERIMENTAL_BACKGROUND_SUBAGENTS is
  persisted in ~/.bashrc; slim `$schema` version mismatch upgraded from
  warn to fail (matching the plugin-pin check's strictness).
- **Docs** — OPENCODE_EXPERIMENTAL_BACKGROUND_SUBAGENTS added to the
  INSTALLATION.md env-var table and the REFERENCE.md Key Contract
  table; REFERENCE.md update.sh row corrected (LiteLLM/Grafana/
  Prometheus get active docker-method updates; only PostgreSQL is
  pinned, display-only).

### Changed

- **Claude Code 2.1.303 → 2.1.304** — released mid-round; bug-fix only.

## [1.31.0] - 2026-10-20

### Changed

- **Component update round** — all managed components updated to
  current stable versions. Each step was gated by a scoped
  `04_validate.sh` run plus runtime smoke tests; final full validation
  passed 174/175 (the single warning is the known-benign pattern of
  `/health` probe bursts tripping MaaS's 4 req/s upstream rate limit —
  all flagged deployments are 429/TPM rate-limit errors that self-heal
  on the next successful call).
  - **LiteLLM 1.102.1 → 1.106.0** — closes critical
    privilege-escalation GHSA-7hp6-4w63-5g45 (CVSS 9.9, fixed in
    1.102.2; exploitable by authenticated internal users on the
    UI-login path). Compatible with our
    setup: config.yaml is template-generated and read-only mounted
    (1.103 config-ownership is a no-op here), master-key boot
    enforcement passes, no response cache or MCP/stdio in use. Behavior
    notes: Admin UI sessions must re-login (session-token format
    changed in 1.104); budget-exceeded now returns 422 instead of 429
    (validation's 429 check targets router cooldown policy —
    unaffected). PostgreSQL dump taken before the upgrade via
    `06_backup.sh`.
  - **Grafana 13.2.2 → 13.2.4** — fixes CVE-2026-15577,
    CVE-2026-33374, CVE-2026-93294, CVE-2026-95502 (all Medium) and
    strips sensitive headers from oauth2 cross-host redirects.
  - **opencode 1.18.34 → 1.19.3** — stays on the 1.x line (OpenCode 2
    deliberately not adopted). Session sharing removed in 1.19.1;
    updates are no longer automatic — use `/update`.
  - **oh-my-opencode-slim 2.2.25 → 3.0.5** — major version. Template
    updated for the v3 config schema: `backgroundJobs.readContextMinLines`
    and `readContextMaxFiles` removed (dropped by v3 with no
    replacement); all other keys (presets, council, fallback,
    multiplexer, companion) survive unchanged. Background orchestration
    enabled on the v1 host via `OPENCODE_EXPERIMENTAL_BACKGROUND_SUBAGENTS=true`,
    now persisted to `~/.bashrc` by `03a_opencode.sh` (mirroring the
    `OPENCODE_ENABLE_EXA` pattern; the installer also passes
    `--background-subagents=yes`). Pins bumped in `03a_opencode.sh`, both opencode
    templates, INSTALLATION.md, and REFERENCE.md. Bundled slim skills
    are not delivered on v1 hosts — unchanged from 2.2.25 (v1
    limitation, not a regression).
  - **Codex CLI 0.157.1 → 0.163.0** — the retired zsh-fork shell
    backend was never enabled here (no flags in config); the bundled
    default-model change does not apply (our config pins
    `model = "glm-5.3"`).
  - **Claude Code 2.1.283 → 2.1.303** — the 2.1.302 permission-mode
    change affects headless `claude -p`/SDK sessions only; interactive
    TUI sessions behind the LiteLLM proxy are unaffected.
  - **Pi agent 0.87.1 → 1.3.0** — major version. The managed install
    (`~/.pi/agent/bin/pi`, which shadows the npm global on this host)
    was updated via `pi update --self`. `models.json` needed no changes
    — the generated custom-provider shape (`baseUrl` with `/v1`,
    `openai-completions`) already matches the 1.3.0 schema. The TUI is
    now fullscreen by default; set `"tuiMode": "regular"` in
    `~/.pi/agent/settings.json` to restore the previous behavior.

## [1.30.0] - 2026-09-29

### Changed

- **Routing strategy default: `least-busy` → `usage-based-routing-v2`** —
  per-minute TPM-aware selection. Each request goes to the key with the
  lowest TPM usage in the current minute (random tie-break among the
  least-used), and a key is skipped when the request's input tokens
  alone would exceed its remaining per-minute TPM. Evidence from the
  24h spend logs: least-busy pins sequential traffic to the
  first-listed key (LiteLLM 1.102.1 tie-break is `min(range(...))` over
  in-flight counts, which are all zero for sequential requests;
  observed distribution 523/256/67/11/5 requests across 5 keys on
  glm-5.3, 249 client-visible 429s, one key hitting its 1M TPM upstream
  limit while four idled). This supersedes the 1.29.0 rejection of v2,
  which overlooked v2's input-token pre-check. `usage-based-routing-v2`
  added to the `--routing-strategy=` valid values; the override itself
  is unchanged.
- **429 graceful-degradation tuning** so parallel bursts degrade
  instead of cascading (post-change telemetry showed bench-on-first
  429 emptying the whole pool in a chain reaction, producing
  zero-success minutes): `RateLimitErrorAllowedFails: 8 → 3` (tolerate
  a few upstream 429s per key before benching); `num_retries: 3 → 6`
  (7 attempts survive re-picks of a hot key — v2 does not count tokens
  from failed calls — and still rotate); `allowed_fails: 3 → 1` (bench
  flaky keys faster on non-429 failures); `cooldown_time: 30 → 60` (a
  benched key returns with its in-flight requests drained and the
  upstream per-minute window rolled, instead of returning still-hot
  and re-429ing; the client-facing `retry-after` when the whole pool
  is benched is 60s, but that state is rare under softened benching).
- **Dropped `optional_pre_call_checks: [enforce_model_rate_limits]`** —
  verified against LiteLLM 1.102.1 source: its TPM/RPM raise carries
  `num_retries=0`, so a single hot deployment 429'd the client
  immediately without trying the other four healthy keys (the exact
  "tool waits when one deployment cools down" symptom).
  `usage-based-routing-v2` already enforces per-key tpm/rpm at the
  routing level (TPM input-token aware, RPM pre-call), so the check was
  redundant. `enable_pre_call_checks: true` remains for context-window
  filtering. 04_validate.sh now asserts routing-level enforcement via
  the strategy instead of the dropped check (warn, not fail, when a
  non-default strategy is selected via override).

### Docs

- REFERENCE.md: router settings table, Load Balancing prose, and the
  pooled-limit note updated for `usage-based-routing-v2` routing-level
  enforcement.
- Grafana dashboard (version 24): five panel descriptions re-attributed
  — router-level client 429s now come from v2's "no deployment can
  serve the request" path (pooled per-minute TPM exhausted), not the
  dropped pre-call check; the deployment-limit stat panels reworded
  for skip-and-rotate semantics.

## [1.29.1] - 2026-09-28

### Fixed

- grafana_shots.py: the capture now waits out up to two 35s
  auto-refresh cycles when datasource query requests drop during page
  load, so panels that failed to load are re-queried before the
  screenshot instead of capturing false "No data" panels (observed:
  24 dropped queries in one capture, requiring Prometheus
  ground-truth to adjudicate). If drops persist after two cycles, a
  warning recommends verifying empty panels against Prometheus; the
  run still succeeds. The drop counter counts only `/api/ds/query`
  requests, and the docstring states the trigger scope (page load
  onward).
- 07_dashboard_shots.sh: the timing hint no longer promises "~30s"
  when extra refresh waits apply.

## [1.29.0] - 2026-09-28

### Changed

- **Routing strategy default: `simple-shuffle` → `least-busy`** —
  in-flight-aware selection (the deployment with the fewest active
  requests, with retry across deployments). Analysis of the Sep-27 429
  storm showed parallel 400-700K-token requests colliding on single
  API keys under random shuffle; least-busy spreads concurrent
  requests one-per-deployment. `usage-based-routing-v2` was evaluated
  and rejected: its TPM counters only update on completion, so it
  cannot see in-flight requests (upstream limit confirmed 1M TPM per
  API key). The `--routing-strategy=` override is unchanged.
- **Dashboard capacity calibration for a 5-key install** (was 3
  keys): RPM thresholds yellow 1400 / red 2000 (4 models × 500
  pooled); TPM thresholds yellow 14,000,000 / red 20,000,000. Panel
  descriptions updated: 10 deployments per model (5 API keys × 2 API
  formats); upstream pool 500 RPM / 5M TPM per model, with each key's
  budget shared by its two wire-format deployments. Dashboard
  version 23.

### Fixed

- **"Models Healthy" semantics** — query `min by` → `max by`: a model
  now counts as healthy only when every one of its deployments is
  healthy, matching the panel description (previously a model with
  one healthy and nine outage deployments counted as healthy).
- **Provider-filter asymmetry documented** on Error % and
  Total/Successful/Failed Requests: failures cannot be filtered by
  `$provider` (some failure series lack the `api_provider` label), so
  provider selection scopes the success side only.
- grafana_shots.py: browser lifecycle is exception-safe (try/finally
  on all exit paths), login response closed, graceful errors for an
  existing OUT file and page-load timeout, truncation notice at the
  12000px capture cap, stale "43-panel" comment fixed.
- 07_dashboard_shots.sh: the chromium-missing hint no longer suggests
  the pip3 step when the playwright module is already installed.

### Docs

- REFERENCE.md: the LiteLLM baseURL Core Rule is now SDK-accurate —
  raw OpenAI-compatible clients (Codex, Pi) require `:4000/v1`;
  opencode's ai-sdk and Anthropic-format clients use `:4000` (no
  `/v1`); the Pi tool-connections row corrected accordingly. Router
  table and prose updated for `least-busy`.
- AGENTS.md: the helpers enumeration lists all seven files (added
  versions.sh, grafana_shots).
- INSTALLATION.md: ordering prose names 07_dashboard_shots.sh;
  bootstrap prose lists all flags; the 03d section covers the npm
  install path; the PostgreSQL endpoint row is `db:5432` (compose
  network only, port not published).
- README.md: upgrade-preservation wording is precise (.env, the
  generated LiteLLM config, and Docker volumes are preserved;
  tracked repo files, including config templates, are reset).
- PostgreSQL added to the update.sh Infrastructure component lists
  (pinned, display-only, never auto-updated).

## [1.28.0] - 2026-09-27

### Changed

Grafana dashboard data-fidelity pass: 7 rows + 37 panels (44 total, was
43) — one new panel, IDs renumbered 1-44, dashboard version 22, eleven
queries changed.

- **New panel "429s to clients by model"** (Errors & Health) —
  proxy-level 429s from
  `litellm_proxy_total_requests_metric_total{status_code="429"}`,
  including router-level pre-call `enforce_model_rate_limits` rejections
  that never reach a deployment and were previously invisible
  dashboard-wide. The Errors & Health chart band is now a uniform 4× w6:
  Errors by model | 429s to clients by model | Error status codes |
  Deployment state.
- **Deployment state** — `sum by` → `max by`: shows the worst single
  deployment state per model (0/1/2) instead of a lossy sum; in-segment
  value labels hidden (color + tooltip carry the signal).
- **Error-family panels exclude internal health-check traffic**
  (`api_key_alias!="litellm-internal-health-check"`): Error %,
  Total/Successful/Failed Requests, Errors by model, Error status codes
  pie. Health-check traffic was ~65% of deployment failures and ~59% of
  successes in a default window, including phantom series for removed
  models. RPS/RPM keep it deliberately (real pool consumption) — the
  client-impact vs deployment-health split is now clean.
- **Cache hit ratio (requests)** — zero-fill idiom: models with requests
  but no misses now compute to a literal 100% instead of "no data".
- **RPM/TPM stat thresholds aligned to pooled enforcement** — RPM yellow
  840 / red 1200 (4 models × 300 pooled; was 600/3000); TPM yellow
  8,400,000 / red 12,000,000 (new — 1.27.0 carried no TPM thresholds
  after removing the stale 6000/30000 values).
- **Latency panels** — descriptions note the s→ms axis auto-scaling
  (titles keep "(P95, s)").
- **TPM limits stat** — reads "1M" (was "1 Mil").
- **Total Requests** — description notes the ±1 `increase()`
  extrapolation artifact.
- README.md: one line for `scripts/07_dashboard_shots.sh`.
- Validation and docs synced to the new panel structure (04_validate.sh,
  INSTALLATION.md, REFERENCE.md, SKILL.md).
- **Template variables `$model` and `$provider`** — custom allValue
  `.*`: "All" now truly matches all series including unlabeled ones.
  Previously Grafana's explicit-list expansion silently excluded
  health-check traffic from the RPS/RPM stats (under-reporting by
  exactly the health-check rate) and excluded glm-5.1's Anthropic-format
  deployments (no `api_provider` label) from Models Healthy and the
  Deployment state timeline (23 vs 20 deployment series visible).
- **"RPM by model"** — the health-check series is now visible and named
  (`label_replace` on the empty label → "health-check", pinned gray) —
  real pool consumption, previously invisible. A real client-requested
  alias (claude-glm-5.1) also now appears (pinned teal, pre-empted in
  Errors by model and 429s to clients as well).
- **"Spend by tool" / "Spend by tool × model"** — pie and table grew
  h8 → h14, table sorted with `sort_desc()`: all ~10 rows visible
  without scrolling, TOTAL footer pinned.
- **"Deployment state"** — description documents the legend's
  current-state behavior and the full color key (green Healthy /
  orange Degraded / red Outage): Grafana 13.2.2's state-timeline legend
  lists only current states.
- **"RPM by model" / "TPM by model"** — h10 → h14 so six-row legends
  fit; rows below shifted accordingly.
- Data-fidelity verified by five screenshot review rounds (three
  comparing every stat and legend value against per-panel Prometheus
  ground truth) — all values match within drift tolerance.

## [1.27.0] - 2026-09-27

### Added

- **Visual dashboard verification** — new `scripts/07_dashboard_shots.sh`
  + `scripts/helpers/grafana_shots.py`: screenshot capture for visual
  dashboard verification (Grafana cookie auth, tall-viewport full render,
  band output sized for vision-model review). `04_validate.sh` reports
  the capability (pass/skip — validation gains no hard dependency).
  Docs updated: SKILL.md (script table + verification loop),
  REFERENCE.md, INSTALLATION.md, AGENTS.md.
- `.gitignore`: ignore `__pycache__/` (python bytecode from the new
  helper).

## [1.26.0] - 2026-09-27

### Changed

Grafana dashboard UX redesign: triage-first row order (At-a-glance →
Errors & Health → Rate Limits & Capacity → Latency → Tokens → Cache →
Cost & Budget), 7 rows + 36 panels (43 total, was 44).

- Per-model color system: glm-5.3 blue, glm-5.2 purple, glm-5.1 yellow,
  deepseek-v4.1-flash orange; red/green reserved for error/health
  semantics. Semantic status-code pie colors.
- Units and aggregation windows in panel titles; panel array cleaned
  (sequential IDs, visual order).
- 429 status-code description corrected: proxy-enforced pre-call
  rejections happen before a deployment is chosen, so they do not
  appear in the deployment-level status panel. One query change: the
  status-code pie excludes status-less failures (documented in the
  panel description).

### Fixed

- Grafana container memory limit 256m → 512m (reservations 64m →
  128m): the redesigned dashboard's full render exceeded the old
  ceiling (container restarts mid-render at 94% idle usage).
- Validation and docs synced to the new panel structure (04_validate.sh,
  INSTALLATION.md, REFERENCE.md, SKILL.md).

## [1.25.2] - 2026-09-27

### Changed

- Coding tool updates via `scripts/update.sh --all`: oh-my-opencode-slim
  2.2.24 → 2.2.25 (SLIM_VERSION pin and opencode config templates
  synced), Codex CLI 0.156.1 → 0.157.1, Claude Code 2.1.281 → 2.1.283.
  All tool smoke tests re-validated after the updates (170 checks
  passed). Restart running coding tools to pick up the new versions.

## [1.25.1] - 2026-09-27

### Changed

- Prometheus v3.14.0 → v3.15.0 (latest stable, released 2026-09-25).

## [1.25.0] - 2026-09-27

### Fixed

Enforce pooled TPM/RPM limits pre-call. Per-deployment `tpm: 1000000` /
`rpm: 100` were never enforced: `routing_strategy: simple-shuffle` treats
them as routing weights only, so the pooled 3M TPM (3 keys × 1M) was
advisory. The proxy now enforces them as real caps.

- 02_litellm.sh + config.yaml.template: three new router settings —
  `enable_pre_call_checks: true` (pre-call deployment filtering; oversized
  prompts fail fast with a context-window error instead of going
  upstream), `optional_pre_call_checks: [enforce_model_rate_limits]`
  (per-deployment tpm/rpm enforced as caps before the call; over-pool
  requests get HTTP 429 with a `retry-after` header), and
  `allowed_fails_policy: {RateLimitErrorAllowedFails: 8}` (upstream 429s
  tolerated up to 8 times per 30s window before cooldown; other error
  types keep `allowed_fails: 3`).
- 04_validate.sh: two new router checks — pre-call TPM/RPM enforcement
  and 429-specific `allowed_fails_policy` (both `fail`, not `warn`).
- Supersedes the 1.24.0 resilience claim that "provider rate limits
  surface as retryable errors": over-pool traffic now gets a clean
  proxy-generated 429 + `retry-after` instead of upstream cooldown
  cascades.
- REFERENCE.md + Grafana dashboard: synced router-settings docs and the
  429 status-code description with proxy-enforced 429s.

## [1.24.0] - 2026-09-26

### Changed

- Disabled client-side model fallback in the slim plugin config
  (`fallback.enabled: false`). The plugin's fallback was sticky: once a
  session switched models it never returned to its primary, and under
  rate-limit storms it often landed on an equally saturated model
  (observed `glm-5.2 → glm-5.2` re-fallback loops). Agents now always
  run on their primary model; provider rate limits surface as retryable
  errors and opencode re-attempts with growing backoff. LiteLLM still
  provides key-level resilience by retrying across same-model
  deployments (one per MaaS key).
- REFERENCE.md: documented dormant fallback chains in the model-mapping
  legend and preset notes.
- 04_validate.sh: slim-config check now expects `fallback.enabled == false`
  (was asserting the old enabled state).

## [1.23.0] - 2026-09-25

### Fixed

Round of fixes from a 3-seat end-to-end council review (~60 findings,
live-verified before fixing; 0 HIGH issues remaining after a fresh oracle
quality pass).

**Agent runbooks (SKILL.md):**
- Option 6a add-key runbook corrupted `.env` when followed verbatim
  (missing quote-strip on `HUAWEI_MAAS_API_KEY_COUNT`).
- Wrong project path (`~/…` → `/home/oh-my-coding-maas-gateway` with a
  locate fallback), invalid `"models": ["all"]` key-mint example, missing
  deepseek-v4.1-flash 50% off-peak tier, stale model names in the
  recovery table.

**Dry-run contract (now side-effect-free everywhere):**
- 02_litellm.sh: dry-run no longer rewrites the live config.yaml
  (bind-mounted into the running proxy) or creates backups — renders to
  a temp file with a diff summary; skips prereq installs and key
  validation.
- 03a–03d: dry-run skips prereq installs and the live-proxy requirement
  — a fresh machine can now preview a full install.
- bootstrap.sh: dry-run skips core prereq installs, the bootstrap lock,
  the standalone clone, and the standalone upgrade pull (the destructive
  reset fallback is unreachable in dry-run); "Would run" lines show real
  invocations.
- 04_validate.sh: dry-run skips prereq installs (args now parsed before
  the prereq block).

**Upgrade path:**
- 02_litellm.sh port handler no longer force-kills the live stack's own
  containers on idempotent re-runs (live-confirmed: containers matching
  `litellm_*` were `docker rm -f`'d on every upgrade, killing in-flight
  requests); genuinely stale containers are still removed, foreign ones
  still refused.
- bootstrap.sh non-interactive upgrades warn loudly (counting discarded
  commits/changes) before `git reset --hard`.
- update.sh: docker compose invocations pass `-f` (previously worked
  only from the project dir); npm updates detect non-writable prefixes
  and use sudo (mirrors 03b/03c); slim bump validates the new version
  before installing; slim bumps now also sync the version references in
  INSTALLATION.md and REFERENCE.md (stops recurring doc drift); removed
  a lingering RETURN trap and dead code.

**Masked failures:**
- 03c: jq failure on `~/.claude.json` no longer logs success.
- 04_validate B2 "Config parses as valid JSON" now actually validates.
- 03d: pi installer failures now reach the PATH-refresh/recovery
  guidance instead of aborting silently.
- bootstrap: 05_skill failures now reflected in the summary line and
  exit code.
- 03c "Overwriting existing settings" warning now describes the actual
  merge (existing keys preserved).

**Security:**
- All 18 authenticated curl calls (`Authorization: Bearer` +
  `x-api-key`) migrated to `curl --config -` stdin — keys no longer
  visible in `ps` (extends the v1.9.8 Grafana-password pattern to every
  call site).
- 01_env.sh and 03x config writes now `umask 077` — secret temp files
  are never world-readable during writes.
- install-skill.sh validates `--name` (rejects `/`, `..`, whitespace).
- prompt_password rejects empty input (empty DB/Grafana passwords
  previously surfaced only as confusing compose failures).

**Validation fairness:**
- B3 no longer hard-fails the supported "no direct provider" config.
- Section G (cross-tool key isolation) no longer runs under
  `--litellm-only`.
- `fail_n` skip counts reconciled with the actual check inventory.
- Pre-flight now probes all MaaS keys (extras warn; key 0 still fails).

**Grafana:**
- "Cached input tokens" panel moved into the Tokens row for correct
  collapse grouping (rendered in Tokens but was collapse-owned by
  Cache).
- Stale DeepSeek rate-limit text updated to v4.1-flash limits (1M TPM /
  100 RPM).
- "Models Healthy" counts a model healthy only when all its deployments
  are healthy; the requested_model/litellm_model_name label mix is now
  documented in the panel description.

**Misc:**
- LOG_TAG removed everywhere (dead code; docs described a mechanism that
  never existed); KEYS_FROM_ENV dead block, dead AUTO_YES check, and a
  dead DRY_RUN branch removed.
- 01_env: Ctrl-C now actually interrupts (INT/TERM traps exit); an
  exported key count no longer silently drops preserved extra keys;
  `.env` user comments survive re-runs; key-provenance messages
  accurate.
- keys.sh `mint_or_reuse_key` documented as rotate-and-replace (what it
  always did); dead variable removed.
- bootstrap scope menu accepts comma-combos (`1,3,5`); install-dir
  prompt shows the real path; project version no longer printed twice.
- mask_key masks short keys; models.sh header lists all consumers; 03a
  checks the installed plugin dir (not just the config entry); 03b backs
  up model_catalog.json; 05_skill header matches actual headless
  behavior; 02 validates routing strategy at entry; portable port-grep
  (GNU `\b` removed).

### Docs

- INSTALLATION/REFERENCE/README truth-sync: slim 2.2.24, LOG_TAG claims
  replaced with real output, non-interactive reset documented, dashboard
  sections corrected (Tokens 4 / Cache 3 / Cost 3, render order), helper
  tables completed, `--virtual-key=` flags documented, config.yaml
  structure synced to the generator, mint description fixed, restore
  behavior clarified, dry-run contract documented.

## [1.22.0] - 2026-09-24

### Added

- **Version visibility during install and update** — bootstrap's final
  summary now prints a component version table (project, opencode,
  oh-my-opencode-slim, codex, claude-code, pi, LiteLLM, PostgreSQL,
  Prometheus, Grafana) via the new `helpers/versions.sh`;
  02_litellm.sh logs the Docker image versions being deployed; update.sh
  shows the project version alongside its per-component
  current-vs-latest table.

### Changed

- **Components refreshed to latest** (via `./scripts/update.sh --all`) —
  oh-my-opencode-slim 2.2.21 → 2.2.24 (v1-host compatible: runtime deps
  pin @opencode-ai/* 1.18.32, exactly our opencode version), LiteLLM
  v1.101.0 → v1.102.1, Codex CLI 0.155.1 → 0.156.1, Claude Code
  2.1.280 → 2.1.281. Grafana (13.2.2), Prometheus (v3.14.0), pi (0.87.1),
  and opencode (1.18.32) were already current. PostgreSQL stays
  deliberately pinned at 16-alpine (major upgrades are manual — data
  dir format changes).

## [1.21.5] - 2026-09-24

### Fixed

- **Pi install failed on fresh machines** — the pi.dev installer now
  installs the pi wrapper to `~/.pi/agent/bin`, but 03d_pi.sh's
  post-install PATH refresh only checked the legacy locations
  (~/.local/bin, ~/.npm-global/bin, pi-node dirs, /usr/local/bin), so a
  fresh-machine install ended with "pi binary not found after install"
  and exit 1 even though pi had installed successfully. `~/.pi/agent/bin`
  is now in the refresh list.
- **"Installed: unknown" after installer-path installs** — the
  `~/.pi/agent/bin` wrapper execs a managed binary whose shebang resolves
  node via PATH, but pi-node dirs were only added to PATH when they
  contained pi (the installer puts only node there). The refresh now
  adds pi-node dirs that contain node, so the freshly installed pi runs
  immediately.
- **uninstall.sh** now removes the pi.dev installer's managed binaries
  (`~/.pi/agent/bin`) and cleans its `.bashrc` PATH entry — previously
  only the legacy pi-node layout was cleaned.

## [1.21.4] - 2026-09-23

### Fixed

- **Slim plugin version now enforced at runtime** — the plugin spec in
  `opencode.json.template` is pinned (`oh-my-opencode-slim@2.2.21`) so
  opencode resolves the exact version instead of whatever its package
  cache holds; `update.sh` bumps the pin alongside `SLIM_VERSION` and
  the `$schema` URL on slim updates.
- **update.sh help text** now accurately states that the slim and docker
  methods also bump pinned versions in tracked files, commit them, and
  regenerate tool configs.
- **05_skill.sh refresh failures** are no longer swallowed — any failed
  refresh produces an accurate error message and a non-zero exit.
  `helpers/skills.sh` install helpers now propagate `cp`/`mkdir` failures
  (`|| return 1`) instead of masking them, and 05_skill.sh verifies the
  refreshed content with `cmp`.
- **uninstall.sh** removes previously-escaped opencode artifacts:
  `.oh-my-opencode-slim/` state dir, `tui.json`, `package.json`,
  `package-lock.json` (node_modules prompted), and timestamp-less
  `*.bak` config backups.
- **REFERENCE.md** `install-skill.sh` row corrected (takes `--name=` /
  `--source=`, installs into all detected agents; standalone utility,
  not called by 05_skill.sh).
- Stale "v1.15/v1.16" comment in 04_validate.sh updated; `.opencode/.gitignore`
  now covers node_modules and package files.

## [1.21.3] - 2026-09-23

### Fixed

- **Observer image input: `attachment` → `modalities`** — `attachment: true`
  on the model entry does not enable image input in opencode's read tool;
  the tool checks `capabilities.input.image`, populated only from
  `modalities.input`. Replaced `"attachment": true` with
  `"modalities": { "input": ["text", "image"], "output": ["text"] }` on
  both deepseek-v4.1-flash entries in `opencode.json.template`. Verified
  against opencode source (transform.ts `unsupportedParts` check) and
  confirmed in the v1.18.32 binary. Direct MaaS vision test confirmed
  (model described a complex image correctly through the gateway).

## [1.21.2] - 2026-09-23

### Fixed

- **Observer could not read images natively** — opencode's read tool
  refused image files ("this model does not support image input") because
  the provider config did not declare image support, so the observer
  degraded to external OCR (tesseract). Added `"attachment": true` to the
  deepseek-v4.1-flash entries in `opencode.json.template` (both provider
  blocks), verified against the opencode config schema. Image routing
  itself was already working (plugin intercept → @observer delegation).
- **Deprecated `multiplexer.zellij_pane_mode` removed** from the slim
  template — the plugin warned the key is ignored (the warning was visible
  in the test screenshot that motivated this fix).
- Add-a-model instructions (models.sh header, INSTALLATION.md,
  REFERENCE.md, SKILL.md) now mention setting `"attachment": true` in
  `opencode.json.template` for image-capable models.

## [1.21.1] - 2026-09-23

### Fixed

- **05_skill.sh never refreshed installed skill content** — the script
  skipped any agent that already had the skill, so installed SKILL.md
  copies drifted stale on every upgrade (the v1.21.0 SKILL.md changes
  never reached installed copies). The script now compares each installed
  copy against the repo SKILL.md: identical copies are skipped ("Up to
  date"), stale copies are refreshed in place, and `--dry-run` previews
  the refresh without writing. `helpers/skills.sh` gained a shared
  `skill_dest_path()` plus generic install/exists/uninstall helpers,
  removing the per-tool path duplication.

## [1.21.0] - 2026-09-23

### Added

- **Observer agent enabled** (8th agent, from the oh-my-opencode-slim
  plugin) — read-only visual analysis specialist ("The Silent Witness"):
  interprets images/screenshots/PDFs/diagrams, OCR-extracts exact text,
  returns structured observations. Runs on deepseek-v4.1-flash (the only
  vision model), single-model by design — a blind glm fallback would
  hallucinate confident-looking "observations"; LiteLLM already provides
  key-level resilience via 2N deployments.
- **Image auto-routing** — paste a screenshot and the plugin intercepts
  the image bytes, saves them to disk, strips them from the orchestrator
  message, and nudges delegation to @observer; structured text returns to
  the orchestrator (raw image bytes stay out of the main context window).
  `image_routing` omitted → auto-resolves to "auto". Zero cost in
  text-only sessions.
- **deepseek-v4.1-flash primary for explorer + librarian (both tiers)
  and fixer (Balanced only)** — 1M context vs glm-5.1's 192K max input,
  3.6× cheaper input, 9× cheaper cache hits. Fallback is glm-5.2 (not
  glm-5.1) to preserve 1M context on failover. Designer unchanged
  (observer owns vision, designer owns taste); orchestrator/oracle/
  council unchanged (glm reasoning core).

### Changed

- **Preset cost profile** — Default −22%, Balanced −32% (modeled, peak
  pricing; cache-hit and off-peak amplify).
- **B4 validation** — 36 → 45 preset checks (+2 observer checks
  replacing the disabled check, +8 deepseek drift assertions).

### Removed

- **Deprecated council config keys** — `timeout`,
  `councillor_execution_mode`, `councillor_retries`: absent from the
  pinned 2.2.21 schema, dead config (tolerated but meaningless).

### Migration

- Re-run `./scripts/03a_opencode.sh` to apply the new presets; restart
  opencode (preset changes are not hot-reloaded).

## [1.20.0] - 2026-09-22

### Added

- **deepseek-v4.1-flash** — 1M context, 1M max input, 384K max output, 96K
  max reasoning, 1M TPM / 100 RPM. Pricing: $0.30/M input, $1.20/M output,
  $0.03/M cache-hit; off-peak (13:00–00:00 UTC = 21:00–07:59 GMT+8) at 50%:
  $0.15/M input, $0.60/M output, $0.015/M cache-hit. First multimodal
  model — image input (JPEG/PNG/GIF/WebP) verified end-to-end through the
  gateway in both formats: OpenAI `image_url` content blocks and Anthropic
  base64 `image` source blocks (the LiteLLM bridge translates correctly).
  Thinking mode via `thinking: {"type": "enabled"|"disabled"}`; reasoning
  surfaces as `reasoning_content`. `reasoning_effort` is accepted (HTTP 200)
  but honoring is unverified — the codex catalog keeps
  `supports_reasoning_effort: false` (conservative).
- **VISION_MODELS catalog array** (models.sh) — plain-name list of models
  accepting image input, mirroring REASONING_MODELS. `validate_catalog`
  checks membership; `emit_deployment` emits `supports_vision: true/false`;
  04_validate.sh adds `EXPECTED_VISION_TRUE/FALSE` checks.
- **Dynamic capability validation** — 04_validate.sh A4 expected counts
  (off-peak blocks, capability flags, reasoning true/false) are now derived
  from catalog array lengths (MODEL_COUNT / OFF_PEAK_COUNT /
  REASONING_COUNT / VISION_COUNT) instead of hardcoded model counts.

### Removed

- **deepseek-v4-pro, deepseek-v4-flash** — replaced by deepseek-v4.1-flash.
  Catalog is now 4 models; total deployments are 4 models × N keys ×
  2 formats = 8N (was 10N).

### Migration

- Rename `--model deepseek-v4-pro` / `deepseek-v4-flash` references to
  `deepseek-v4.1-flash` (`claude-` prefixed variants likewise).
- Regenerate the gateway config: `./scripts/02_litellm.sh`.
- Re-run the tool config steps (`./scripts/03a_opencode.sh` … `03d_pi.sh`)
  or the full bootstrap to refresh `opencode.json`, `model_catalog.json`,
  and `models.json`.

## [1.19.2] - 2026-09-21

### Fixed

- **SKILL.md `\s` portability fix actually applied** — v1.19.1 CHANGELOG
  claimed this fix but the sed command failed due to quoting; `\s`
  remained in SKILL.md:237. Now correctly replaced with `[[:space:]]`.
- **pg_dump stderr redirect order** — `> file 2>&1` sent both streams
  to the dump file, so DUMP_ERR was always empty. Changed to
  `2>&1 > file` so stderr is captured and stdout goes to the file.
- **emit_deployment local vars** — added `OFF_PEAK` and `op_*` to local
  declaration (v1.19.1 only declared model-field vars).
- **INSTALLATION.md "sections A–F"** → "A–G" (section G cross-tool key
  isolation exists since v1.9.4).
- **SKILL.md "one per API key"** → "two per API key — one per format"
  (2N = N OpenAI + N Anthropic per key).
- **REFERENCE.md stale SKILL.md description** — "deterministic install
  procedure" → "operational tasks (health checks, recovery, debugging)".
- **REFERENCE.md stale "Step 7"** → "Recovery table" (SKILL.md has no
  numbered steps).
- **REFERENCE.md scripts table** — added `install-skill.sh` row.
- **INSTALLATION.md helpers table** — added `is_interactive`.
- **README.md** — added Backup section with 06_backup.sh commands.

## [1.19.1] - 2026-09-21

### Fixed

- **Restore into non-empty DB** — `06_backup.sh` used plain `pg_dump` (no
  DROP statements); restore into a populated DB failed on existing objects
  despite the prompt saying "REPLACE". Added `--clean --if-exists` to
  pg_dump so the dump includes DROP-then-CREATE.
- **B4b crash on corrupt config** — unguarded `jq` under `set -euo pipefail`
  killed validation with no summary if the slim config was corrupt JSON.
  Added guard with `2>/dev/null` and fail message.
- **validate_catalog OFF_PEAK gap** — missing field-count check for
  OFF_PEAK_PRICING entries; malformed entry could generate invalid YAML
  → gateway down. Added 5-field shape validation.
- **`((errors++))` set -e landmine** — post-increment returns exit 1 when
  errors=0; future bare callers under `set -e` would die silently. Changed
  to `errors=$((errors + 1))`.
- **update.sh slim $schema drift** — slim version bump sed'd 03a_opencode.sh
  but not the template `$schema` pin, recreating the stale-template bug
  on every bump. Now seds both files and commits them together.
- **SKILL.md stale metric name** — `litellm_request_total_latency_seconds_sum`
  (4th occurrence missed by v1.17.2). Fixed to
  `litellm_request_total_latency_metric_sum`.
- **Backup EXIT trap signals** — trap didn't cover Ctrl-C/SIGTERM. Added
  `trap 'exit 130' INT` and `trap 'exit 143' TERM` so EXIT trap fires
  exactly once on any exit path.
- **pg_dump stderr discarded** — `2>/dev/null` threw away actionable
  diagnostics. Now captured and printed on failure.
- **A0 stderr suppressed** — validate_catalog errors were hidden; failure
  message said "run validate_catalog" (a function, not a command). Now
  prints stderr inline.
- **fail_n 33 stale** — B4 now has 36 checks; updated count and message.
- **Stale log_action references** — removed from INSTALLATION.md helpers
  table and syntax docs (function removed in v1.9.8).
- **"8N total" → "10N"** — INSTALLATION.md:106 stale from 4-model era.
- **GNU \s portability** — SKILL.md list-models command used GNU-only
  `\s`; changed to `[[:space:]]` for BSD/macOS compatibility.
- **emit_deployment local vars** — `read` variables weren't `local`,
  leaking to global scope. Added `local` declaration.

## [1.19.0] - 2026-09-20

### Added

- **emit_deployment() function** — extracted 60-line duplication in
  02_litellm.sh (OpenAI/Anthropic blocks were copy-pasted). Config output
  verified byte-identical.
- **validate_catalog()** — cross-validates MODELS/OFF_PEAK_PRICING/
  REASONING_MODELS arrays in models.sh. Checks field counts, name
  membership (OFF_PEAK/REASONING ⊆ MODELS). Wired into 02_litellm.sh
  (pre-generation guard) and 04_validate.sh (A0 check).
- **Preset drift validation** — B4b checks verify Huawei-MaaS-* presets
  match LiteLLM-* with prefix substitution. Catches drift when one
  preset is updated but the other isn't.
- **Council fallback arrays** — councillors now have 2-model fallback
  arrays (e.g., `["LiteLLM/glm-5.3", "LiteLLM/glm-5.2"]`) matching the
  v1.13.0 fallback treatment every other agent received. Schema-verified
  (slim @2.2.21 `additionalProperties: {}` allows arrays).

### Changed

- **02_litellm.sh** — emit_deployment() takes 6 params (model_entry,
  key_idx, name_prefix, provider_prefix, api_base_env, bridge). Both
  config generation loops are now one-liners.
- **04_validate.sh** — council model assertions updated from string
  equality to array index + length checks.

## [1.18.0] - 2026-09-20

### Added

- **PostgreSQL backup script** (`scripts/06_backup.sh`) — `pg_dump` to
  `backups/litellm_YYYYmmdd_HHMMSS.sql` with chmod 600, prune to `--keep N`
  (default 10), `--restore FILE` with `ON_ERROR_STOP=1` and EXIT trap to
  ensure LiteLLM restarts, `--dry-run` mode. `umask 077` prevents
  world-readable tmp files. `backups/` added to `.gitignore`.
- **Postgres in update.sh components** — display-only ("pinned — major
  upgrades are manual; use 06_backup.sh restore procedure"). Never
  auto-updated (PGDATA compatibility).

### Fixed

- **Restore false success** — psql without `ON_ERROR_STOP=1` exits 0 on
  SQL errors; restore would report success even on corrupt dumps. Added
  `-v ON_ERROR_STOP=1`.
- **Dump tmp world-readable** — `${OUT}.tmp` created with default umask
  (644); sensitive data readable during dump. Added `umask 077`.
- **Restore can leave LiteLLM down** — abnormal exit between stop/restart
  left gateway down. Added EXIT trap.
- **`--keep 08` octal crash** — `$((KEEP + 1))` treated leading zero as
  octal. Fixed with `$((10#$KEEP + 1))`.
- **`--restore=` empty value** — silently ran backup instead of erroring.
  Added empty-value check.
- **AGENTS.md project structure** — updated `01-05` → `01-06`.

## [1.17.3] - 2026-09-20

### Fixed

- **Smoke-test model switched to glm-5.1** — validation and install scripts
  used deepseek-v4-flash (RPM 3) for smoke tests; back-to-back runs caused
  429s misread as "key invalid" → unnecessary key rotation. Switched to
  glm-5.1 (RPM 100) in 04_validate.sh (B5/D4/E4/F4) and 03a/03b/03c/03d
  key-reuse probes. A5 all-models loop unchanged.
- **backup_with_prune() helper** — .bak files accumulated at 9 sites
  without pruning (only 02_litellm.sh capped at 3). Extracted shared
  helper to common.sh with glob-based prune (space-safe). Replaced all
  9 call sites. Accumulated .bak piles pruned to 3.
- **SKILL.md runbook smoke model** — example still used
  deepseek-v4-flash; switched to glm-5.1.
- **Helpers tables** — added backup_with_prune to common.sh description
  in INSTALLATION.md and REFERENCE.md.

## [1.17.2] - 2026-09-20

### Fixed

- **SKILL.md list-models command broken** — `grep -E '^\s*"'` matched
  OFF_PEAK_PRICING/REASONING_MODELS entries, producing garbage like
  `glm-5.2|13`. Replaced with array-scoped `sed -n '/^MODELS=(/,/^)/p'`.
- **SKILL.md metric names wrong** — `litellm_total_requests` etc. →
  `litellm_proxy_total_requests_metric_total` etc. (verified against live
  Prometheus: 17/21/12 series respectively).
- **SKILL.md add-model instructions** — missing REASONING_MODELS and
  OFF_PEAK_PRICING steps. Added to SKILL.md, models.sh header, REFERENCE.md
  and INSTALLATION.md helpers tables.
- **INSTALLATION.md stale panel count** — "39-panel" → "44-panel" (line
  475 already said 44).
- **REFERENCE.md config.yaml example stale** — predates v1.15/v1.16;
  added off_peak_pricing, capability flags, description, organization.
- **REFERENCE.md model_info table** — added 7 missing field rows.
- **SKILL.md off-peak verification runbook** — new "Verify Spend and
  Off-Peak Discount" section with live-verified `/spend/logs` endpoint
  docs, off-peak window math, and real examples.
- **REFERENCE.md glm-5.1 tier bias** — documented that tracked spend
  uses ≥32K-tier rates for all requests; actual bill ~25-40% cheaper
  for <32K requests.
- **INSTALLATION.md cost-efficient usage** — added `--model glm-5.1`
  examples for Codex, Claude Code, and Pi.
- **SKILL.md deployment count** — "N deployments" → "2N deployments"
  (N OpenAI + N Anthropic per model).
- **Helpers table** — added 03d_pi.sh and REASONING_MODELS to models.sh
  description in INSTALLATION.md and REFERENCE.md.

## [1.17.1] - 2026-09-20

### Fixed

- **02_litellm.sh guard exit propagation** — `exit 1` inside
  `echo | while read` pipeline only exited the subshell; script continued
  to `docker compose up -d` which failed opaquely on foreign containers.
  Replaced with `for` loop in main shell so `exit 1` terminates the script.
- **03d_pi.sh stale 8-field comment/read** — documented and parsed 8 fields
  while `models.sh` uses 10 since v1.9.0; `output_cost` silently absorbed
  cache cost fields. Updated to 10-field format matching `models.sh:11`.
- **Slim template $schema pin stale** — `oh-my-opencode-slim@2.2.18` in
  committed template while `SLIM_VERSION="2.2.21"`; self-correcting at
  install via sed but repo template was stale. Updated to `@2.2.21`.
- **model_catalog.json reasoning contradictions** — deepseek-v4-pro/flash
  had `supports_reasoning_effort: true` but `models.sh` and generated
  `config.yaml` set `supports_reasoning: false`. Codex users saw reasoning
  options for models that don't support them. Fixed to `false`/`[]`.
- **glm-5.3 missing `low` reasoning level** — Huawei docs say high+low;
  catalog listed only `high`. Added `low`.
- **glm-5.2 missing reasoning levels** — `models.sh` documents 7 levels
  (max/xhigh/high/medium/low/minimal/none); catalog listed only `high`.
  Added all 7 levels. Verified against live MaaS API: all 7 return
  HTTP 200 with reasoning_content.

## [1.17.0] - 2026-09-20

### Fixed

- **Pre-commit hook was a no-op** — `grep -qF "^${file}$"` treated `^`/`$`
  as literal characters; the `.env`-blocking control never fired. Fixed
  to `grep -qxF "$file"` (exact fixed-string match).
- **M6 catalog checks were dead code** — `04_validate.sh` re-fetched
  `/v1/models` without auth header (401 → empty → 10 checks silently
  skipped). Fixed to reuse the authenticated response. 10 previously-
  skipped per-model catalog checks now run and pass.
- **G1 shared-key detection never fired** — tool names concatenated
  without separator but detection grepped for a space. Fixed with comma
  separator and awk-based detection.
- **update.sh auto-commits swept entire git index** — `git add && git
  commit` committed all staged work, not just the bumped file. Changed
  to `git commit --only`. Removed `|| true` that swallowed hook
  rejections.
- **Validation skipped on partial update failure** — `update.sh` gated
  validation on `FAILED -eq 0`, skipping it exactly when most needed.
  Now offers validation whenever any update ran.
- **Grafana dashboard layout broken** — "Rate Limits & Budget" row at
  y=76 collided with Cache panels (y=76–96). Row headers appeared after
  their panels, breaking collapse grouping. Re-sequenced y-coordinates,
  moved Cache row header before its panels. Fixed spend table query
  (`instant: true`, `range: false`).

### Added

- **23 new validation checks** for v1.15/v1.16 features:
  - Off-peak pricing block count (4×KEY_COUNT)
  - Capability flag counts (mode, supports_function_calling,
    supports_prompt_caching, supports_reasoning, description,
    organization — each 10×KEY_COUNT)
  - Off-peak placement verification (present for glm-5.2/glm-5.1,
    absent for glm-5.3/deepseek)
  - Balanced preset exact-match assertions (glm-5.1 primary, 2-model
    fallback arrays, oracle fallback is glm-5.3)
  - Default preset exact-match assertions (glm-5.3 primary, all 7
    agents have 2-model arrays)
  - Grafana panel count check (== 44)

### Verified

- **Off-peak billing empirically verified** — natural experiment across
  the peak/off-peak boundary (07:49 → 08:23 Beijing):
  - Off-peak request: spend exactly matched 70% rates (input, output,
    AND cache_read)
  - Peak request: spend matched standard rates
  - The `"13:00-00:00"` UTC string format and midnight wrap work
    correctly in LiteLLM 1.101.0

## [1.16.0] - 2026-09-20

### Added

- **Model capability flags** — All models now have explicit `mode: chat`,
  `supports_function_calling: true`, `supports_prompt_caching`, and
  `supports_reasoning` in `model_info`. Enables LiteLLM parameter
  validation and capability-aware routing.
  - `supports_reasoning`: true for glm-5.3 and glm-5.2 (support
    `reasoning_effort`), false for glm-5.1 and DeepSeek.
  - `supports_prompt_caching`: true for GLM models (cache hit pricing),
    false for DeepSeek (no cache support).
- **Model metadata** — `description` and `organization: Huawei Cloud`
  fields added to all model_info blocks. Visible in LiteLLM Admin UI
  and `/v1/model/info` endpoint.
- `models.sh`: `REASONING_MODELS` array for reasoning_effort support
  lookup.

### Changed

- `02_litellm.sh`: `supports_reasoning()` lookup function added; both
  OpenAI and Anthropic loops now emit capability flags + metadata.
- `config.yaml.template`: Updated all 5 model entries with capability
  flags and metadata for consistency with generated config.
- `models.sh`: Cleaned up duplicate `OFF_PEAK_PRICING` arrays (caused
  by interrupted fixer tasks).

## [1.15.0] - 2026-09-20

### Added

- **Off-peak billing** — Huawei MaaS time-based differential pricing now
  modeled via LiteLLM `off_peak_pricing` in `model_info`. GLM-5.2 and
  GLM-5.1 have off-peak rates (70% of peak) during 21:00–07:59 GMT+8
  (13:00–00:00 UTC). GLM-5.3 and DeepSeek models have flat pricing.
  Configured in `models.sh` via `OFF_PEAK_PRICING` array, emitted by
  `02_litellm.sh` for both OpenAI and Anthropic deployments.
- **Grafana dashboard: Rate Limits & Budget row** — 4 new panels:
  - Deployment TPM limits (stat) — per-model TPM ceiling from config
  - Deployment RPM limits (stat) — per-model RPM ceiling from config
  - Spend by tool (piechart) — USD spend per API key alias (opencode,
    codex, claude-code, pi)
  - Spend by tool × model (table) — granular cost attribution

### Changed

- Dashboard panel count: 39 → 44 (8 row headers + 36 visualization panels).
- `models.sh` now defines `OFF_PEAK_PRICING` array for time-based
  differential pricing (format: `model_name|hours_utc|input|output|cache`).
- `REFERENCE.md` pricing notes updated to document off-peak modeling.

## [1.14.0] - 2026-09-19

### Security

- **LiteLLM 1.98.0 → 1.101.0** — Critical fix: virtual key no longer
  forwarded to Anthropic on the `/anthropic` passthrough route (#29609).
  Also fixes spend updates silently dropped on Postgres deadlocks (#34887)
  and multiple secret-leak paths in verbose logging (#37391, #37373).
- **Grafana 13.2.0 → 13.2.2** — CVE-2026-15815, CVE-2026-76154,
  CVE-2026-79656. Also fixes provisioning folder-rename UID collision.

### Changed

- **Component updates** (via `./scripts/update.sh --all`):
  - LiteLLM 1.98.0 → 1.101.0 — Anthropic `/v1/messages` streaming fixes
    (thinking blocks, tool calls, document blocks), per-key/per-team
    Prometheus rate-limit gauges, fail-closed budget enforcement,
    streaming cost on usage, model deprecation alerts.
  - oh-my-opencode-slim 2.2.18 → 2.2.21 — per-agent `skills_add`/
    `skills_remove` directives, configurable fallback retry delays,
    fix for spaces in provider model names.
  - Codex CLI 0.149.0 → 0.155.1 — reasoning summaries disabled by
    default for new sessions (fixes request rejections from non-OpenAI
    providers like our LiteLLM proxy), experimental worktree support,
    `@`-mention tasks.
  - Pi agent 0.84.2 → 0.85.1 — fixed proxied plain-HTTP requests hanging
    after tool calls (CONNECT tunneling), OpenAI-compatible stream fixes.
    Skips 0.85.0 (bad npm publish).

### Fixed

- `update.sh`: "Skipping validation" answer now actually skips validation
  (previously logged the skip message but ran validation anyway).
- `update.sh`: slim plugin updates now re-apply opencode configs from
  repo templates — the slim installer preserves the existing config
  (leaving a stale `$schema` version) and rewrites `opencode.json` with
  looser permissions; configs are regenerated and `chmod 600`
  re-enforced after every slim update.
- `03a_opencode.sh`: config file permissions are now fixed to 600 even
  when content is unchanged (previously the write was skipped entirely,
  leaving loose permissions set by external installers).

## [1.13.0] - 2026-09-19

### Changed

- **Preset restructure** — Removed LiteLLM-Extended and Huawei-MaaS-Extended
  presets (they relied on deepseek-v4-flash which has very low rate limits:
  TPM 30K, RPM 3). Added LiteLLM-Balanced and Huawei-MaaS-Balanced presets
  (cost-effective: glm-5.1 primary, glm-5.2/glm-5.3 fallback, no deepseek).
- **All agents now have fallbacks** — orchestrator, librarian, explorer, and
  fixer previously had single models with no fallback. All agents now have
  a primary + fallback chain for reliability.
- **Designer variant medium → low** — glm-5.3 doesn't support `medium`
  reasoning_effort (only `high` and `low`). Changed to `low` (enhanced
  reasoning) for compatibility.
- **small_model changed to glm-5.1** — Was deepseek-v4-flash (rate limit
  issues). Now uses glm-5.1 (TPM 1M, RPM 100) for lightweight tasks.
- **ANTHROPIC_SMALL_FAST_MODEL changed to claude-glm-5.1** — Same rationale.

### Added

- **LiteLLM-Balanced preset** — Cost-effective preset using glm-5.1 as
  primary for all agents (~23% cheaper than glm-5.3). Oracle fallback is
  glm-5.3 for critical reasoning quality. All other fallbacks are glm-5.2.
- **Huawei-MaaS-Balanced preset** — Direct MaaS version of the above.

## [1.12.0] - 2026-09-19

### Changed

- **Agent presets reassigned to glm-5.3** — Quality-biased default preset.
  glm-5.3 is now the primary model for orchestrator, oracle, council,
  designer, fixer, and all 3 councillors. glm-5.2 is the fallback (where
  glm-5.1 was before). Librarian and explorer stay on glm-5.1 /
  deepseek-v4-flash for cost efficiency. Updated default models for
  opencode, Codex CLI, and Claude Code CLI. Updated in:
  `oh-my-opencode-slim.json.template`, `opencode.json.template`,
  `config.toml.template`, `03a_opencode.sh`, `03b_codex.sh`,
  `03c_claude_code.sh`, `04_validate.sh`, `REFERENCE.md`,
  `INSTALLATION.md`.

## [1.11.0] - 2026-09-19

### Added

- **glm-5.3 model** — New GLM generation added to the model catalog.
  Specs: 1M context, 128K max output, TPM 1M, RPM 100, cache read support.
  Pricing: $1.40/$4.40 per 1M tokens (input/output), $0.26 cache hit —
  identical to glm-5.2. Updated in: `models.sh`, `config.yaml.template`,
  `opencode.json.template`, `model_catalog.json`, `REFERENCE.md`,
  `README.md`, `SKILL.md`, `bootstrap.sh`.

## [1.10.11] - 2026-09-14

### Fixed

- `02_litellm.sh`: "integer expression expected" error when LiteLLM was
  not already running. `grep -c litellm || echo 0` produced `"0\n0"` (grep
  outputs `0` on no-match AND exits 1, triggering the `|| echo 0` fallback).
  Changed to `|| true` to suppress the exit code without duplicating output.

## [1.10.10] - 2026-09-11

### Added

- **Quality Pass standard in AGENTS.md** — After validation passes,
  spawn a fresh `@oracle` session (no prior context) to review all
  changes. Oracle reports findings, `@fixer` fixes HIGH/MEDIUM issues,
  re-validate, then commit. 12 review categories: bugs, error handling,
  security, simplicity, maintainability, modularity, consistency, QoL,
  documentation, stale references, performance, backwards compatibility.

### Fixed

- Updated stale "Security reminder" note in AGENTS.md to match the
  soft key rotation tip from v1.10.9.

## [1.10.9] - 2026-09-11

### Changed

- **Security warning → tip** — Replaced the alarming 5-step key rotation
  warning with a simple dim tip shown after every install: "If you shared
  your MaaS API key with a coding agent or CI system, consider rotating
  it." Shows in all modes (interactive and non-interactive).

## [1.10.8] - 2026-09-11

### Fixed

- **Suppress security warning in non-interactive mode** — The API key
  rotation reminder no longer shows when `-y`/`--yes` is used (user
  explicitly chose to pass keys via CLI/env).

## [1.10.7] - 2026-09-11

### Fixed

- **Pi installer broken pipe with `-y`** — `yes` infinite stream caused
  SIGPIPE when installer exited, killing it mid-install under `set -e`.
  Replaced with `printf 'y\ny\ny\ny\ny\n'` (finite input, no broken pipe).

## [1.10.6] - 2026-09-11

### Improved

- **Pi install with `-y`** — When Node.js 22+ is already available, Pi is
  now installed directly via `npm install -g` (bypassing the installer
  script entirely, zero prompts). The `script` pseudo-terminal fallback
  only activates when Node.js 22+ needs to be installed by the installer.

## [1.10.5] - 2026-09-11

### Fixed

- **Pi installer prompts with `-y`** — Previous `setsid` approach removed
  tty entirely, causing installer to abort ("No terminal detected; install
  Node.js... then run again"). Now uses `script` to create a pseudo-terminal
  with `yes` piped to auto-answer all prompts (Node.js install, action
  choice, PATH update).

## [1.10.4] - 2026-09-11

### Fixed

- **Pi installer prompts with `-y`** — Pi installer reads from `/dev/tty`
  (not stdin), so `yes |` pipe didn't work. Now uses `setsid` to start
  installer without a controlling terminal — installer detects "No
  terminal" and skips all confirmation prompts automatically.

## [1.10.3] - 2026-09-11

### Fixed

- **Pi installer prompts suppressed with `-y`** — Pi's internal prompts
  ("Install Node.js?", "Choose action") now auto-answered via `yes` pipe
  when `AUTO_YES=true`
- **01_env.sh MaaS key prompt** — errors with clear message when
  `AUTO_YES=true` and no key provided (instead of prompting)
- **uninstall.sh bun/pi-node prompts** — auto-remove when `AUTO_YES=true`
- **update.sh "Run validation?" prompt** — auto-proceeds when
  `AUTO_YES=true`
- **keys.sh fallback prompt** — errors instead of prompting when
  `AUTO_YES=true`
- **docker-compose.yml** — removed redundant env_file comment
- **SKILL.md** — added `-y`/`--yes` and `--api-key=` to bootstrap flags table
- **README.md** — added non-interactive upgrade example

## [1.10.2] - 2026-09-10

### Fixed

- **`-y` flag now suppresses prerequisite install prompts** —
  `helpers/prereqs.sh` `_prereq_prompt()` now checks `AUTO_YES` before
  prompting to install Docker, git, curl, jq, bun, npm, etc.

## [1.10.1] - 2026-09-10

### Fixed

- **`-y` flag now suppresses prompts in child scripts** — Previously only
  guarded bootstrap.sh prompts; child scripts (`01_env.sh`, `03a_opencode.sh`,
  `05_skill.sh`) still prompted for secrets, API keys, and skill install.
  Now exports `AUTO_YES` to children and guards all prompts:
  - `01_env.sh`: auto-accepts generated secrets, skips extra-key collection
  - `03a_opencode.sh`: skips direct-provider API key prompt
  - `05_skill.sh`: auto-installs companion skill

## [1.10.0] - 2026-09-10

### Added

- **`-y` / `--yes` flag** — Non-interactive mode for `bootstrap.sh`.
  Auto-accepts all prompts: install directory, existing install upgrade,
  tool selection (all tools), git pull reset, and companion skill.
  Enables fully automated installs and upgrades via one-liner.
- **`--api-key=KEY` flag** — Pass Huawei MaaS API key via CLI.
  Alternative to `HUAWEI_MAAS_API_KEY` env var. Exported to child scripts.

### Non-interactive usage

```bash
# Fresh install
curl -fsSL .../bootstrap.sh | bash -s -- -y --api-key=sk-xxxx

# Upgrade existing install
curl -fsSL .../bootstrap.sh | bash -s -- -y
```

## [1.9.9] - 2026-09-10

### Fixed

- **INSTALLATION.md** — Updated `03d_pi.sh` description: downloads to temp
  file instead of `curl | sh` pipe (reflects M5 fix)
- **README.md** — Updated `update.sh` note: changes are auto-committed
  instead of requiring manual commit (reflects H4 fix)

## [1.9.8] - 2026-09-10

### Fixed

- **M1: flock availability guard** — `bootstrap.sh` warns and continues if
  `flock` is missing (macOS) instead of misleading "already running" error
- **M3: Config backup rotation** — `02_litellm.sh` keeps only last 3
  backups, preventing indefinite accumulation
- **M4: env_file scope warning** — Added NOTE comments in `docker-compose.yml`
  and `.env.template` about secret leakage via `env_file: .env`
- **M5: Pi installer download** — `03d_pi.sh` downloads to temp file before
  executing instead of `curl | sh` pipe
- **M6: Secret newline validation** — `01_env.sh` rejects secrets containing
  newline characters before heredoc write
- **L1: nvm path detection** — `bootstrap.sh` tries `nvm which default`
  first, falls back to directory listing
- **L2: Grafana password exposure** — `04_validate.sh` uses `--config -`
  heredoc instead of `-u` flag (password not visible in `ps`)
- **L3: Quote KEY_COUNT** — `01_env.sh` now quotes
  `HUAWEI_MAAS_API_KEY_COUNT` in .env heredoc
- **L4: Redundant restart** — `02_litellm.sh` skips restart on fresh
  install (when container wasn't previously running)
- **D8: REFERENCE.md config examples** — Updated glm-5.2 examples to
  show 1M context window (was 198K)
- Removed dead `log_action()` from `common.sh`
- Added `.env.template` comment clarifying `OPENCODE_ENABLE_EXA` is set
  by `03a_opencode.sh` in `~/.bashrc`
- Cleaned stale legacy models (`glm-5`, `deepseek-v3.2`) from local
  codex `model_catalog.json`
- Cleaned old config backups (kept last 3)

## [1.9.7] - 2026-09-10

### Changed

- **Model catalog updated** to match latest Huawei MaaS specs:
  - `glm-5.2`: context window 198K → **1M** (max_tokens and max_input
    198000→1000000)
  - `deepseek-v4-flash`: TPM 60000→30000, RPM 15→3, max_output
    128K → **384K** (128000→384000)
  - `glm-5.1` and `deepseek-v4-pro`: unchanged
- Updated in: `models.sh`, `config.yaml.template`, `model_catalog.json`,
  `opencode.json.template`, `REFERENCE.md`
- Regenerated `config.yaml` and restarted LiteLLM container

## [1.9.6] - 2026-09-10

### Fixed

- **C1: Foreign container destruction guard** — `02_litellm.sh` now only
  removes `litellm_*` containers on occupied ports; foreign containers
  trigger an error instead of being force-removed
- **C2: Key deletion ordering race** — `keys.sh` now mints the new virtual
  key before deleting the old one, preventing auth failures on transient
  minting errors
- **H1: Env-var key validation** — `01_env.sh` now validates extra MaaS
  keys from env vars for placeholder values (matching interactive path)
- **H2: DB_PASSWORD URL-special char check** — `01_env.sh` rejects
  passwords containing `@`, `:`, `/`, `#` that would break DATABASE_URL
- **H3: pi-node removal confirmation** — `uninstall.sh` now prompts before
  removing `~/.local/share/pi-node` (may break other projects)
- **H4: update.sh tracked file mutation** — `update.sh` now warns and
  auto-commits when modifying tracked files (`03a_opencode.sh`,
  `docker-compose.yml`) to prevent future `git pull` failures
- **H5: npm install -g sudo detection** — `03b_codex.sh` and
  `03c_claude_code.sh` detect non-writable npm prefix and use sudo
- **D1: Env var typo** — `HUAWEI_MAAS.ANTHROPIC_API_BASE` → underscore
  in INSTALLATION.md and CHANGELOG.md
- **D2-D3: Helpers table** — models.sh and skills.sh "Used by" columns
  updated in INSTALLATION.md
- **D4: SSH port forwarding** — SKILL.md now includes port 9090 for
  Prometheus
- **D5: PROMETHEUS_RETENTION** — REFERENCE.md "Read by" updated to
  include `04_validate.sh`
- **D6: EXA .bashrc cleanup** — `uninstall.sh` now removes
  `OPENCODE_ENABLE_EXA` from `~/.bashrc`
- **D7: CHANGELOG check count** — Clarified "24 at runtime (32 defined)"

## [1.9.5] - 2026-09-09

### Added

- **24 new validation checks at runtime** in `04_validate.sh` (96 → 120 total, 32 defined — some skipped by conditionals):
  - M1: Slim plugin version match (installed vs `03a_opencode.sh`)
  - M2: Container security hardening applied at runtime (8 checks)
  - M3: Router settings in config (routing_strategy, prometheus callback)
  - M4: Prometheus retention applied (matches `.env`)
  - M5: Grafana dashboard has panels (>0)
  - M6: Model catalog matches `models.sh` (8 checks, 4 models × 2 formats)
  - M7: Virtual key aliases match tool names (4 checks)
  - L1: Docker Compose file validity
  - L2: Container restart policy (4 checks)
  - L3: `LITELLM_SALT_KEY` strength (≥32 chars)
  - L4: Prometheus self-monitoring active

## [1.9.4] - 2026-09-09

### Fixed

- **update.sh npm_latest() crash on bun-only hosts** (GitHub issue #4) —
  `npm view` returned exit 127 when npm not installed (default on bun-only
  hosts), causing `set -e` to abort silently. Added `command -v npm` guard
  with curl-based npm registry fallback so version table populates without npm.

### Added

- **12 new validation checks** in `04_validate.sh` (84 → 96 total):
  - C1: `BIND_ADDRESS` exposure warning (0.0.0.0 vs 127.0.0.1)
  - C2: Git hooks installed (`core.hooksPath` = `.githooks`)
  - H1: Container health status (healthy/unhealthy/starting, not just running)
  - H2: All `HUAWEI_MAAS_API_KEY_N` present in `.env`
  - H3: All-models inference smoke test (was single-model `deepseek-v4-flash`)
  - H4: Cross-tool virtual key isolation (no shared keys between tools)
  - H5: Config freshness (`.env` vs `config.yaml` mtime comparison)

## [1.9.3] - 2026-09-05

### Fixed

- **04_validate.sh grep portability** — replaced GNU-specific `\s` with
  POSIX `[[:space:]]` in 4 grep patterns for portability across systems.
- **uninstall.sh ss guard** — added `command -v ss` check before using
  `ss` for port-wait loop; falls through gracefully if `ss` is absent.
- **uninstall.sh fractional sleep** — `sleep 0.5` → `sleep 1` for
  compatibility with systems lacking GNU coreutils fractional sleep.
- **pre-commit hook fixed-string match** — `grep -q` → `grep -qF` to
  treat filenames as literal strings, not regex patterns.
- **Helper file permissions** — `helpers/models.sh` and `helpers/skills.sh`
  set to 755 for consistency with other helper scripts.

## [1.9.2] - 2026-09-05

### Fixed

- **SKILL.md key-adding formula** — `NEW_INDEX=$((CURRENT_COUNT - 1))`
  would overwrite an existing key. Fixed to `NEW_INDEX=$CURRENT_COUNT`
  (the next available index).
- **SKILL.md model format** — updated to include `cache_read_cost` and
  `cache_creation_cost` fields (stale since v1.9.0 added cache pricing).
- **SKILL.md add-model instructions** — now lists all 5 files that need
  updating: `models.sh`, `config.yaml.template`, `opencode.json.template`,
  `model_catalog.json`, `slim.json.template`.
- **SKILL.md grep portability** — replaced `grep -oP` (Perl regex) with
  portable `grep -E` + `sed` equivalent.
- **SKILL.md uninstall flags** — added missing `--repo` flag to the
  uninstall.sh command table.
- **REFERENCE.md OPENCODE_ENABLE_EXA attribution** — "Set by" column
  corrected from `01_env.sh` to `03a_opencode.sh` (01_env.sh does not
  write this variable).
- **INSTALLATION.md panel count** — "32-panel" corrected to "39-panel
  (7 row headers + 32 visualization panels)" for consistency with
  REFERENCE.md and SKILL.md.
- **INSTALLATION.md choice 7** — corrected from `--tool=opencode,codex`
  to "Interactive — Custom toggle each component on/off".
- **INSTALLATION.md env-var table** — added missing `HUAWEI_MAAS_API_BASE`
  and `HUAWEI_MAAS_ANTHROPIC_API_BASE` entries.
- **02_litellm.sh KEY_COUNT validation** — added numeric check before
  arithmetic comparison to prevent crash on non-numeric `.env` value.
- **04_validate.sh KEY_COUNT validation** — same numeric guard added
  before deployment count calculation.
- **docker-compose.yml Prometheus healthcheck** — added `wget`-based
  healthcheck for consistency with other services.

## [1.9.1] - 2026-09-05

### Fixed

- **Council model validation hardened** — `04_validate.sh` now checks that
  councillor models equal `LiteLLM/glm-5.2` (equality check) instead of
  merely verifying the key exists (truthiness check). Prevents a silent
  model-substitution regression from passing validation.
- **Council labeling caveat documented** — added a note in REFERENCE.md
  explaining that council report labels may show hardcoded example model
  names from the plugin's Council Mode prompt template (`gpt-5.6-luna`,
  `gemini-3-pro`), not the actual configured model. The councillors run
  with `glm-5.2`; verify via LiteLLM logs or Grafana.

## [1.9.0] - 2026-09-05

### Added

- **Cache hit pricing** — added `cache_read_input_token_cost` to glm-5.2
  ($0.26/M) and glm-5.1 ($0.27/M) in LiteLLM config. Enables accurate cost
  tracking when Huawei MaaS serves cached tokens at a discount.
- **Pricing documentation** — updated REFERENCE.md with cache hit column,
  peak/off-peak time intervals (Period 1/2), and glm-5.1 tiered pricing
  (<32K vs ≥32K tokens). Source: Huawei MaaS pricing page.

### Changed

- `helpers/models.sh` — extended model format with `cache_read_cost` and
  `cache_creation_cost` fields.
- `scripts/02_litellm.sh` — emits cache pricing fields when non-zero.
- `configs/litellm/config.yaml.template` — added cache fields for reference.

## [1.8.0] - 2026-09-03

### Changed

- **Disabled LiteLLM no-Redis warning** — set `LITELLM_DISABLE_NO_REDIS_WARNING=true`
  in `docker-compose.yml` for our deliberate single-worker setup. PostgreSQL alone
  is sufficient; Redis is only needed for multi-worker/replica deployments.
  Validation now passes 84/84 with 0 warnings.

### Added

- Documented `LITELLM_DISABLE_NO_REDIS_WARNING` in `INSTALLATION.md` and
  `REFERENCE.md` Key Contract table.

## [1.7.2] - 2026-09-03

### Changed

- **oh-my-opencode-slim pinned v2.2.15 → v2.2.18** — updated SLIM_VERSION
  in `03a_opencode.sh`, `$schema` URL in slim template, and doc references
  in INSTALLATION.md + REFERENCE.md. No breaking changes (same MCP names,
  same default agent MCPS; one new deprecated key `runtimeOverride` which
  we don't use).

### Fixed

- **`.env` missing `OPENCODE_ENABLE_EXA`** — added to actual `.env` file
  (was only in template).

## [1.7.1] - 2026-08-24

### Fixed

- **CHANGELOG section count** — corrected "39→11 sections" to "39→12 sections"
  and added line count (1104→460).
- **CHANGELOG version claim** — deprecated fallback keys are deprecated in
  2.2.15 (not "removed in 2.3.x").

### Added

- **OPENCODE_ENABLE_EXA documented** — added to `configs/.env.template`,
  `INSTALLATION.md` env var table, `REFERENCE.md` Key Contract table.
- **03a_opencode.sh** — ensures `OPENCODE_ENABLE_EXA=1` is persisted to
  `~/.bashrc` during install for custom providers.
- **Websearch documentation** — added to `INSTALLATION.md` (Using opencode
  section) and `REFERENCE.md` (opencode plugin section).

## [1.7.0] - 2026-08-24

### Added

- **Websearch enabled** — opencode's built-in EXA-backed websearch tool is now
  enabled for custom providers (LiteLLM/Huawei-MaaS). Added `OPENCODE_ENABLE_EXA=1`
  to environment and `"permission": {"websearch": "allow"}` to opencode config.
  No EXA API key required.

### Fixed

- **Slim template: deprecated fallback config keys** — removed `timeoutMs`,
  `retryDelayMs`, `retry_on_empty` (deprecated in oh-my-opencode-slim 2.2.15);
  replaced with `fallback.maxRetries`. Fixes startup warning.
- **Slim template: invalid MCP names** — librarian preset referenced
  `websearch` (not an MCP — it's opencode's built-in tool) and `grep_app`
  (wrong name — should be `gh_grep`). Corrected to `["context7", "gh_grep"]`.

### Changed

- **CHANGELOG compacted** — 39 sections → 12 sections, 1104 → 460 lines.
  Pre-1.0, 1.2.x dashboard saga, and 1.4.x component bumps consolidated
  into summary entries. All git tags preserved for rollback.
- **GitHub releases pruned** — 33 → 8 milestone releases. Intermediate
  releases deleted (tags kept for rollback). Kept: v1.6.1, v1.6.0, v1.5.0,
  v1.4.10, v1.3.1, v1.2.0, v1.1.0, v1.0.0.
- **Versioning discipline updated** in AGENTS.md — always bump VERSION +
  CHANGELOG for git tracking; create GitHub releases only for meaningful
  milestones (MINOR, significant PATCH clusters). Batch related changes.

## [1.6.1] - 2026-08-23

### Fixed (regressions from v1.6.0)

- **REFERENCE.md/INSTALLATION.md: dashboard docs done backwards** — previous
  fix read JSON array order instead of gridPos.y render order; corrected
  to Cache(6th)→Cost(7th), Tokens=4, Cost=3, Cache=3
- **bootstrap.sh: invalid menu exit** — `exit 1` on invalid input killed
  entire bootstrap; changed to `continue` to re-prompt inside while loop

### Fixed (new bugs from skeptical review)

- **uninstall.sh: Docker filter AND logic** — `--filter "name=litellm_"
  --filter "name=oh-my-coding"` matched nothing (AND logic); simplified
  to single `--filter "name=litellm_"`
- **uninstall.sh: .bashrc permissions** — `mv "$tmp" "$bashrc"` changed
  .bashrc to 0600; switched to `cat > file` to preserve permissions
- **docker-compose.yml: Grafana password default** — `:-admin` silently
  started with weak password; changed to `:?` fail-fast
- **uninstall.sh: unconditional bun removal** — now prompts
  "Remove bun runtime? (may break other bun projects) [y/N]"
- **01_env.sh: silent .env data loss** — re-run deleted user-added custom
  vars; now preserves unknown vars from existing .env
- **update.sh: relative docker-compose.yml path** — broke when run from
  non-project directory; changed all references to use $PROJECT_DIR

## [1.6.0] - 2026-08-23

### Fixed

- **update.sh: empty version corruption** — slim update used fresh npm
  lookup bypassing validation; now uses pre-validated version with guard
- **uninstall.sh: unquoted glob expansion** — paths with spaces could
  cause rm -rf to delete unintended directories; rewritten with find
- **04_validate.sh: docker missing crash** — docker compose ps under
  set -e killed script with opaque error; added fallback
- **keys.sh: JSON built via string interpolation** — delete request
  body now built with jq -nc for safety
- **keys.sh: silent key deletion failure** — now warns if deletion
  fails before minting
- **04_validate.sh: Grafana password in process args** — credentials
  now passed via curl --config stdin instead of -u CLI arg
- **INSTALLATION.md: misleading --xxx-only flag docs** — clarified
  that these flags include LiteLLM checks

### Fixed (council review)

- **bootstrap.sh: stale Grafana label** — summary said "(anonymous)"
  but login is required; fixed to show login instructions
- **bootstrap.sh: sudo bash recommendation** — removed harmful root
  recommendation that broke file ownership; scripts handle sudo internally
- **bootstrap.sh: invalid menu choice** — typing `q` or invalid input
  silently triggered full install; now exits with error
- **REFERENCE.md: false binary removal claim** — docs said binaries
  aren't removed by uninstall, but they are; corrected
- **REFERENCE.md: dashboard docs errors** — fixed section order
  (Cost/Cache swapped), panel counts (32 viz panels, not 39), per-section
  counts (Tokens=3, Cost=7, Cache=0)
- **INSTALLATION.md: dashboard panel count** — corrected 39→32 panel
  references and section order
- **uninstall.sh: bun removal warning** — now warns before removing
  ~/.bun (may break other bun projects)
- **uninstall.sh: destructive docker down warning** — now warns before
  `docker compose down -v --rmi all` (irreversible data loss)
- **update.sh: repo file mutation** — now backs up files before sed -i
  and logs a visible warning
- **models.sh: false SSOT claim** — docs said "edit this file only"
  but 5+ files needed; corrected in models.sh, INSTALLATION.md, REFERENCE.md
- **prereqs.sh: sudo guard at source time** — moved from source-time
  exit to function-call-time check; validation no longer crashes without sudo

### Changed

- **Grafana: anonymous access disabled** — login now required
  (admin user + password from .env). Health endpoint still unauthenticated.
- **Docker container hardening** — added init:true,
  no-new-privileges, cap_drop:ALL to all services

### Updated

- LiteLLM v1.95.0 → v1.98.0 (credential header redaction, SSE keepalive, spend perf)
- Prometheus v3.13.2 → v3.14.0 (stack overflow fix, shutdown CPU bug)
- Grafana 13.1.2 → 13.2.0 (CVE-2026-17183 security fix, new dashboard features)
- oh-my-opencode-slim v2.2.10 → v2.2.15
- Codex CLI 0.146.0 → 0.149.0 (agents dashboard, codex doctor)
- Claude Code 2.1.232 → 2.1.241
- Pi agent 0.83.0 → 0.84.2
- entrypoint.sh health-check patch is now a no-op (LiteLLM v1.97.0+
  removed the probe text; patch kept for backward compatibility)

## [1.5.0] - 2026-08-06

### Fixed (council review)

- **Validation thresholds**: replaced hardcoded `>= 6` with `$MODEL_COUNT`
  in `04_validate.sh` — validation now self-adjusts to catalog size
- **Docker image tag generation in update.sh**: `tag_prefix` was parsed
  but never used in sed, producing invalid image references — now correctly
  interpolates `:v` prefix for LiteLLM/Prometheus and `:` for Grafana
- **run_filtered return values**: update.sh now checks exit codes and
  reports failures instead of false success
- **opencode.json permissions**: regenerated to 600 (was 644, exposed
  virtual key)
- **Stale model references removed**: regenerated opencode.json and
  pi models.json via `03a_opencode.sh` + `03d_pi.sh` — removed `glm-5`
  and `deepseek-v3.2` that were no longer in catalog
- **Slim template version synced**: `@2.2.9` → `@2.2.10` in
  `oh-my-opencode-slim.json.template`

### Added

- **Unknown flag rejection** in update.sh (project rule compliance)
- **npm_latest timeout** (15s) to prevent hanging on slow registry
- **Repo file mutation warnings** in update.sh before editing
  `docker-compose.yml` and `03a_opencode.sh`
- **Stale model recovery** entry in SKILL.md Recovery table
- **--dry-run** documented in README.md
- **Repo file mutation** documented in README.md

### Council Review

Three councillors (alpha/gpt-5.6-luna, beta/gemini-3-pro, gamma/claude-opus-5)
reviewed the project from code quality, architecture, and security/UX
perspectives. All agreed on the fixes above. See council report for details.

## [1.4.0] - 2026-08-04

Consolidates v1.4.0–v1.4.10: component upgrades, preset redesign,
update.sh script, and coding tool updates.

### Changed

- **Prometheus upgraded v3.2.1 → v3.13.2 (LTS)** — security fixes
  (CVE-2025-4673, CVE-2023-45289), 2x faster regex matching, XOR2 encoding,
  native histogram support. v3.13 is a Long Term Support release.
- **LiteLLM upgraded v1.89.3 → v1.95.0** — Claude Opus 5 support, Rust
  backend for Anthropic API, SAML 2.0 SSO, cost optimization page,
  improved streaming performance.
- **Grafana upgraded 11.5.2 → 13.1.2** — two major version jump. Dynamic
  dashboards, Git Sync, revamped gauge visualization, quick filters.
- **oh-my-opencode-slim upgraded v2.0.5 → v2.2.10** — custom subagent
  permissions, project-local customization, native cmux/kitty multiplexer,
  task reconciliation improvements, webfetch config.
- **Presets redesigned and renamed** — `Full`/`Core` → `Default`/`Extended`
  based on model composition. Default uses GLM only (reliable, RPM=100);
  Extended adds deepseek-v4-flash for faster exploration. `deepseek-v4-pro`
  removed from all presets (too expensive, RPM=3). Variants updated to
  valid Huawei MaaS reasoning_effort values (`high` only, no `max`).
- **deepseek-v4-flash rate limits** — RPM 3 → 15, TPM 30,000 → 60,000
  (Huawei MaaS revised quotas).

### Added

- **`scripts/update.sh`** — component update script with interactive
  multi-select, `--check`, `--all`, `--dry-run` flags. Supports 8
  components (opencode, slim, Codex, Claude Code, Pi, LiteLLM, Grafana,
  Prometheus). Integrated into bootstrap.sh for existing installs.
- **Coding tools updated**: opencode 1.17.17 → 1.18.13, Codex CLI
  0.144.5 → 0.146.0, Claude Code 2.1.218 → 2.1.222, Pi agent 0.80.3 →
  0.83.0. Re-minted stale Claude Code virtual key.

### Updated

- REFERENCE.md: preset table, agent→model mapping, update.sh entry
- INSTALLATION.md: preset descriptions, updating coding tools section
- SKILL.md: update instructions, grouped layout documentation
- scripts/04_validate.sh: preset name checks

## [1.3.0] - 2026-07-22

Consolidates v1.2.0–v1.3.1: dashboard overhaul, cache panels, plugin upgrade.

### Added

- **Cache section** — new Grafana dashboard section with 3 panels:
  Provider cache reads (timeseries, tok/min), Cache misses/min
  (timeseries, req/min), Cache hit ratio (stat with threshold
  coloring, one per model).
- **Cache hit ratio panel** — `1 - (sum by (model) (rate(cache_misses)) / sum by (model) (rate(total_requests)))`. Thresholds: red → yellow(10%) → green(30%).

### Changed

- **oh-my-opencode-slim plugin upgraded v2.0.5 → v2.2.5** — custom
  subagent permissions, project-local customization, native
  cmux/kitty multiplexer, Windows path normalization, flatten council
  dispatch, task rejection contracts. No breaking changes.
- **Deployment state panel** — timeseries → state-timeline (colored
  blocks). 0=Healthy (green), 1=Degraded (orange), 2=Outage (red).
- **Cache panel queries** — added `sum by (model)` + `* 60` to match
  token panel pattern (per-minute, grouped by model).
- **Cache panel units** — `short` → `tok/min` / `req/min`.
- **Stat panel thresholds** — added yellow/red to RPS, RPM, TPS, TPM,
  Total cost.
- **Tokens section** — Input, Cached input, Output, Reasoning (4
  panels in one row).
- **Dashboard layout** — 39 panels across 7 sections.
- **Documentation** — INSTALLATION.md, SKILL.md, REFERENCE.md synced
  with 39-panel / 7-section layout.

### Fixed

- **Total Requests undercounting** — query only counted success.
  Fixed to sum success + failure.
- **Cache hit ratio label mismatch** — divided metrics with
  incompatible label sets. Fixed with `sum by (model)` aggregation.
- **Cache panel legendFormat** — escaped braces → `{{model}}`.
- **Gauge panel not rendering** — gauge/bargauge types don't render
  in Grafana 11.5.2. Settled on `stat` with area graph.

## [1.1.0] - 2026-07-06

Consolidates v1.1.0–v1.1.6: companion skill, portability, rate limits.

### Added

- **Companion skill installation** (`scripts/05_skill.sh`) — after
  validation, bootstrap prompts to install SKILL.md as a skill into each
  detected coding agent. Idempotent, `--no-skill` flag to skip.
- **`scripts/install-skill.sh`** — install ANY skill into all detected
  coding agents. Supports `--name=`, `--source=`, `--dry-run`.
- **`helpers/skills.sh`** — install/uninstall helpers for each agent tool.
- **SKILL.md redesigned** — operational companion with interactive menu
  (6 options + context-only default).
- **Non-root warning** — bootstrap warns when not running as root (v1.1.6).

### Changed

- **GLM model rate limits** — `glm-5`, `glm-5.1`, `glm-5.2` now all use
  100 RPM and 1M TPM (was 30 RPM / 500K TPM). (v1.1.1)
- **README slimmed** (292 → 107 lines) — details moved to INSTALLATION.md.
- **INSTALLATION.md expanded** — per-tool usage, monitoring, remote access,
  services table, coding tools table, companion skill table.
- **Pipeline extended** — 01 → 02 → 03a-03d → 04 → 05 (companion skill).
- **macOS/BSD portability** — replaced `grep -oP`/`grep -qP` with
  portable `sed`/`grep -E` equivalents. (v1.1.4)

### Fixed

- **bun install fails without unzip** — auto-installs `unzip` before
  running bun installer. (v1.1.5)
- **Uninstall skill scoping** — `uninstall.sh --tool=claude` no longer
  removes companion skill from other agents. (v1.1.3)
- **Key-mint stdout pollution** — diagnostics redirected to stderr,
  restoring key-on-stdout contract. (v1.1.3)
- **Helper output consistency** — `keys.sh`/`prereqs.sh` switched from
  raw `echo` to `log_*` functions. (v1.1.1)
- **Standalone mode unbound variable** — `version_compare` crash when
  `PROJECT_VERSION="unknown"`. (v1.1.0)
- **Claude skill path** — legacy `~/.claude/commands/` → `~/.claude/skills/`.
- **curl|bash argument passing** — `bash --` → `bash -s --` in README.

## [1.0.0] - 2026-07-06

First stable release.

### Added

- **`VERSION` file** — bootstrap reads and displays version in banner and
  summary. Existing-install detection compares local vs installed version.
- **`scripts/uninstall.sh`** — customizable uninstall: remove single agent,
  subset, all configs, Docker stack, or everything. Supports `--tool=`,
  `--docker`, `--repo`, `--all`, `--dry-run`, `--yes`, interactive menu.
- **MaaS API key validation at prompt time** — invalid keys trigger
  warning and re-prompt instead of failing later.
- **`is_interactive()`** — checks `/dev/tty` (not stdin) so prompts work
  under `curl | bash`.
- **`run_with_spinner()`** — animated spinner for long operations.
- **`log_desc` / `log_done`** — cyan info line before each step, green dim
  completion line after.
- **Prereq explanations** — each prerequisite shows a reason explaining
  what it is and why it's needed.
- **`refresh_path()`** — adds `~/.opencode/bin`, `~/.bun/bin`,
  `~/.local/bin`, nvm, pi-node paths after install.
- **Fresh install option** — existing install detection offers pull updates
  vs fresh install (uninstall + reclone). Default: pull updates.
- **Port conflict handling** — detects and stops stale containers on
  required ports.
- **`flock` locking** via `.bootstrap.lock` to prevent concurrent corruption.
- **AGENTS.md CLI UX Standards** — documented interactive prompt standards,
  output formatting, menu design, summary sections.

### Changed

- **`log_step`** — bold green box-drawing header (`┌── Title ──┐`).
- **`mint_or_reuse_key`** — deletes existing key by `key_id` before minting.
- **Docker compose down** in uninstall runs directly with fallback `docker rm -f`.

### Fixed

- `strip_jsonc` was non-functional — Python read `sys.argv[1]` but file
  was passed via stdin. Fixed to `sys.stdin.read()`.
- Invalid MaaS API key accepted at install time — pre-flight check now
  hard-fails on HTTP 401/403.
- `curl` calls in `prereqs.sh` had no timeout — added `--max-time 60/120`.
- `grep -c ... || echo "0"` produced `"0\n0"` on zero matches.
- `04_validate.sh`: extracted helpers to eliminate duplication.
- `LOG_TAG="system"` for prereq installs (was leaking into filtered output).
- Docker prompt default changed to `y` (was `n`, blocking non-interactive).

## [0.6.0] - 2026-07-02

### Added

- **Pi coding agent support** (`scripts/03d_pi.sh`) — install, virtual key
  minting, config generation. Bootstrap menu option 6, `--tool=pi` flag.
- Validation Section F: pi binary, config, provider, and smoke test checks.
- **`BIND_ADDRESS` env var** for remote access (default `127.0.0.1`).

### Changed

- **Tool scripts renumbered** to group under step 03 with letter suffixes
  (`03a_opencode.sh`, `03b_codex.sh`, `03c_claude_code.sh`, `03d_pi.sh`).
  Adding a new tool is now `03e_*.sh` — no renumbering needed.

### Fixed

- Pi model field mapping: `contextWindow` uses `max_tokens`, `maxTokens`
  uses `max_output`.
- Stale script references in docs updated for new names.

## [0.5.0] - 2026-07-02

Major refactor: interactive-first thin-sequencer model.

### Changed

- **Install pipeline refactored** — bootstrap is now a thin orchestrator;
  installation is interactive by default for both humans and agents.
- **Scripts renamed** to numbered domain-owned names (`01_env.sh`,
  `02_litellm.sh`, etc.). `scripts/lib/` → `scripts/helpers/`.
- Every step self-sources `.env` and is independently runnable.
- **curl|bash is now the default install and upgrade method.** Bootstrap
  detects existing repo and pulls updates, or clones fresh.
- **SKILL.md rewritten** as agent supervisor+wrapper procedure (105 lines).
- `05_claude_code.sh` merges existing `~/.claude/settings.json` instead
  of destructively overwriting.
- `helpers/keys.sh` uses free `/v1/models` probe instead of paid inference
  for virtual key validation.

### Added

- **`INSTALLATION.md`** — canonical install reference.
- **`helpers/keys.sh`** — `resolve_master_key` + `mint_or_reuse_key`.
- **`helpers/common.sh`** — `source_env`, `retry_curl`, `strip_jsonc`,
  `mask_key`, logging, prompts, `run_filtered`.
- **`helpers/models.sh`** — `MODELS` array, single source of truth.
- All scripts reject unknown flags with error.

### Removed

- `--agent` flag and all fail-fast/non-interactive branches.
- `3_mint_key.sh` (folded into `helpers/keys.sh`).

## [0.4.0] - 2026-06-29

### Added

- **Claude Code CLI integration** (`4c_install_claude_code.sh`) — installs
  CLI, mints virtual key, writes `~/.claude/settings.json`, disables VSCode
  extension auto-install.
- **Huawei MaaS Anthropic-compatible endpoint** — dual-format deployments:
  OpenAI (`openai/` prefix) + Anthropic (`anthropic/` prefix) for all models.
- **Distributed prerequisite installation** — each script installs its own
  prereqs via `scripts/lib/prereqs.sh`. Scripts are independently runnable.
- **Tool selection menu** in bootstrap — interactive 6-option menu with
  `--tool=all|litellm|opencode|codex|claude` for non-interactive selection.
- `configs/claude-code/.env.template` — reference for Claude Code config.
- Validation Section E: Claude Code CLI checks.

### Changed

- **SKILL.md restructured** — 825 → 372 lines. 10 steps → 8 steps in 4
  phases.
- **README.md rewritten** — human-first comprehensive page with architecture
  diagram, Quick Start, install modes.

### Removed

- Prometheus alerting rules (`alerts.yml`) — no Alertmanager configured.
- 7-day baseline lines from Grafana dashboard panels.

## [0.1.0] - 2026-06-26

Initial release plus early iterations (v0.2.0–v0.3.0: Prometheus/Grafana
observability stack, Codex CLI integration).

### Added

- Deterministic install procedure (`SKILL.md`) with preconditions, actions,
  postconditions, and recovery actions.
- One-click agent install prompt in `README.md`.
- `--litellm-only`, `--agent`, `--dry-run` modes.
- 6 Huawei MaaS models: `glm-5.2`, `glm-5.1`, `glm-5`, `deepseek-v4-pro`,
  `deepseek-v4-flash`, `deepseek-v3.2`.
- 4 presets (LiteLLM/Huawei-MaaS × Full/Core).
- 3-councillor council system (alpha/beta/gamma).
- Virtual key auto-minting with idempotent reuse.
- Multi-key load balancing (`HUAWEI_MAAS_API_KEY_0..N`).
- Comprehensive validation: 54 checks (full) / 14 (litellm-only).
- Idempotent installation — safe to re-run.
- `REFERENCE.md` with architecture, endpoints, preset/model mapping, repair guide.
- **Prometheus + Grafana observability stack** (v0.2.0) — 12-panel dashboard,
  recording rules, `PROMETHEUS_RETENTION` env var, `GRAFANA_ADMIN_PASSWORD`
  auto-generation, validation Section C (6 observability checks).
- **Codex CLI integration** (v0.3.0) — `3b_install_codex.sh`, model catalog,
  custom `litellm_proxy` provider with `wire_api = "responses"` (HTTP SSE).

### Fixed

- `set -e` traps in install/validate scripts — command substitutions could
  trigger `set -e` before error handlers, causing silent script death.
- Key rotation warning now shows even when validation fails.
- Grafana datasource UID mismatch, subquery syntax, dashboard variable
  filters (v0.2.0).
- Codex CLI WebSocket transport avoided — LiteLLM v1.89.3 WebSocket bug
  workaround with HTTP SSE (v0.3.0).

### Known Limitations

- **Linux only** — no macOS or Windows support.
- **Requires Docker + Docker Compose v2** — not bundled.
- **Requires a Huawei MaaS API key** (ap-southeast-1 region).
- **Inference smoke test requires a valid MaaS key**.
