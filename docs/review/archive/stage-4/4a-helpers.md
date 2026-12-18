# Stage 4a — Helpers line-by-line review (dossier)

Status: **CLOSED — gate approved 2026-12-18** (all 9 proposals + 4 oracle findings)
Built: 2026-12-18 · branch `opencode-v2` @ `8c905a1` (dossier) → `a9869c7` (implementation)
Scope: `scripts/helpers/` — common.sh, versions.sh, keys.sh, models.sh,
skills.sh, mcp.sh, prereqs.sh, grafana_shots.py (1,748 lines shell + 256
Python). Fold-in: the single versions manifest.

## Evidence base

- **Static**: `bash -n` clean on all 7 shell helpers; `py_compile`
  clean on grafana_shots.py; shellcheck not installed on this box
  (noted — not a blocker; the helpers predate and follow the repo's
  style rules).
- **Cross-reference audit**: every exported function grepped for
  live callers (all 26 audited functions are used — no dead helpers);
  every `source helpers/*.sh` line mapped against each header's
  "Sourced by" comment.
- **Live probes (2026-12-18)**: LiteLLM `/key/list` + `/key/info`
  response shapes (grounds §3); dashboard panel count (grounds §8);
  the `.env` master-key sed extraction (works — this box's key is
  genuinely 9 chars, initially mistaken for a parse bug).

## 1. common.sh (375 lines) — [KEEP] core + 2 proposals

- **[KEEP]** The whole core is sound and load-bearing: `source_env`,
  `retry_curl` (with the documented stdin-buffering for
  `--config -`), `strip_jsonc`, `mask_key`, `version_compare` /
  `version_ge` (the non-numeric-component guard zeroes
  `1.2.0-rc1` → equal to `1.2.0` — acceptable floor semantics),
  `backup_with_prune` (timestamped glob = chronological prune),
  `is_interactive` (the ENXIO-aware `/dev/tty` check — the AGENTS.md
  standard), the `prompt_*` family (case-insensitive, uppercase
  default, prefix validation), `run_filtered`, `run_with_spinner`,
  `log_*` (box-drawing sized to content). Usage audit: every
  function has live callers outside the helpers.
- **[KEEP]** Helpers deliberately do NOT `set -euo pipefail` — they
  are sourced libraries; the flag belongs to the calling script.
  Correct as-is.
- **[PROPOSE-1]** The header doc block (lines 16–22) omits
  `log_desc` and `log_done` — both live (8 and 11 callers outside
  helpers). Two-line doc addition.
- **[PROPOSE-2]** `run_with_spinner`'s mktemp fallback
  (`echo "/tmp/.spinner.$$"`) is a predictable path in world-writable
  `/tmp`: on a multiuser box a pre-created file (sticky bit) makes
  the redirect FAIL — the fallback can break the spinner rather than
  save it. mktemp virtually never fails; when it does, failing loudly
  beats a predictable path. Change: drop the fallback, return 1.
  LOW severity.

## 2. versions.sh (122 lines) — [PROPOSE-3] THE FOLD-IN

Current pin locations (verified by grep):

| Pin | Lives in | Read by |
|---|---|---|
| `SLIM_VERSION="3.0.9"` | **03a_opencode.sh:31** — the only pin outside versions.sh | 03a directly; `slim_version()` greps it (05:706, 05:811, update:118); update.sh:515 seds it |
| `REA_AGENTS_VERSION` / `DRAWIO_MCP_VERSION` / `NODE_MCP_MIN_VERSION` / `OPENCODE_MIN_VERSION` | versions.sh | 03a/03d/04/05/update (all source versions.sh) |
| Docker image tags (litellm v1.113.2, postgres 16.16-alpine3.25, prometheus v3.17.0, grafana 13.4.0) | docker-compose.yml | `compose_image_tag()` (02:469, update:199–220) |
| codex / claude / pi versions | no pins — npm-latest at install time (by design, 03b/03c/03d) | — |

**[PROPOSE-3 — the plan's fold-in]** Move `SLIM_VERSION` into
versions.sh so every stack pin lives in one manifest:

- versions.sh gains `SLIM_VERSION="3.0.9"` beside
  `OPENCODE_MIN_VERSION` (the floor comment already says they bump
  together).
- 03a drops its line-31 definition; it already sources versions.sh
  (line 39) before the first use (line 202) — no ordering change.
- update.sh:515 seds versions.sh instead of 03a.
- `slim_version()` collapses from grep-parse to
  `echo "${SLIM_VERSION:-}"` — all three callers source versions.sh.
- **Docker image tags stay in docker-compose.yml** (deliberate
  boundary): compose is the file Docker actually reads — copying
  tags into versions.sh would create a second copy to keep in sync.
  `compose_image_tag()` already gives single-parse semantics. The
  manifest rule: versions.sh owns pins that have no native home;
  compose owns compose-native pins. Document this in versions.sh's
  header.

No [QUESTION] here — this is the plan's own directive and all
callers were verified.

## 3. keys.sh (240 lines) — [KEEP] core + 1 proposal

- **[KEEP — live-verified]** The alias-rotation N+1 loop is
  **necessary, not waste**: `/key/list` returns only hashed key IDs
  (`{"keys":["<hash>",...]}` — probed 2026-12-18), no aliases;
  `/key/info?key=<hash>` is the only way to find the alias
  (`.info.key_alias` — probed). 5 keys on this box; the 50-key cap
  with its clear warning is a sane guard. (This falsifies a
  would-be "collapse to one call" simplification.)
- **[KEEP]** Mint-before-delete ordering + the collision
  delete-and-retry (LiteLLM enforces unique aliases) — the user
  always holds a working key. The `--dry-run` and `--no-budget`
  paths are correct.
- **[KEEP]** `resolve_master_key`'s env → .env → tty chain; the sed
  quote-stripping verified against this box's `.env`.
- **[KEEP]** `validate_maas_key`'s `|| echo "000"`: on curl failure
  `http_code` becomes `"000\n000"`, which still falls to the
  unreachable wildcard — conservative and correct in outcome.
  Noted, no change.
- **[PROPOSE-4]** `for attempt in $(seq 1 $max_attempts)` —
  `attempt` is not declared `local`; it leaks into caller scope.
  One-word fix.

## 4. models.sh (143 lines) — [KEEP] core + 1 proposal

- **[KEEP]** The 10-field MODELS format, `validate_catalog`'s subset
  and field-count checks, the per-account-pool limits comment
  (stage-1a-verified), the off-peak pricing block, and the
  "to add/remove a model" checklist (accurate: names every file
  that must move together).
- **[PROPOSE-5 — doc fix]** The REASONING_MODELS comment (~line 66)
  says "glm-5.3: high/low, always thinks" — **stale**. The council
  review established **low/high/max** (low = lightweight, high =
  enhanced, max = deep, default max). Update the comment to the
  council-verified mapping; sync the deepseek wording with the
  catalog's current phrasing.

## 5. skills.sh (136 lines) — [KEEP] core + 1 proposal

- **[KEEP]** The per-tool companion-skill functions and the
  directory-bundle functions; the 600/700 chmod discipline; the
  4-tool path mapping (Agent Skills standard — stage-3-verified).
- **[PROPOSE-6]** `bundle_is_current` compares src→dest only: a file
  **deleted** from the vendored bundle stays in the installed copy,
  undetected — while the comment overclaims ("NEW/STALE both → not
  current"). Fix: add the reverse check (a dest file absent from
  src → not current) — ~4 lines; makes drift detection complete and
  the comment true. (`bundle_install_one`'s rm - rf + cp -r still
  converges on refresh; this only gates whether refresh happens.)

## 6. mcp.sh (362 lines) — [KEEP] everything

- **[KEEP]** The whole writer contract: umask 077,
  `_mcp_write_if_changed` (compare-before-write + 600 enforcement
  even on no-op), `backup_with_prune`, per-tool native shapes
  (opencode `.mcp.servers` with JSON-array command; claude/pi
  `.mcpServers`; codex sentinel block + plain-table strip).
  Register/unregister/verify round-trips were live-verified in
  stage 3.
- **[KEEP]** The codex awk `ENVIRON` trick (no `-v` escape
  processing on TOML content) and the plain-table strip's
  header/sentinel fall-through (a foreign sentinel opener is never
  swallowed headless).
- **[KEEP]** `_mcp_read_json`'s `grep -q '/'` JSONC heuristic —
  `strip_jsonc` is string-safe, so false positives (URLs) are
  harmless.
- **[KEEP]** `mcp_toml_parse_ok` (tomllib ≥ 3.11, dup-header
  fallback) and `mcp_toml_count_header`.
- No changes proposed.

## 7. prereqs.sh (370 lines) — [KEEP] everything

- **[KEEP]** The prompt/auto mode contract; `_prereq_sudo` +
  `export -f` (used by the unsudoed `bash -c` children — correct);
  apt-update-once; every ensure_* idempotent.
- **[KEEP]** `npm_install_global`'s writable-prefix-or-sudo (used
  by 03b/03c/03d/04).
- **[KEEP — noted]** `_node_mcp_is_pi_managed`'s realpath handling:
  the XDG_DATA_HOME-absolute-only rule (a relative value can never
  silently disable the exclusion) is deliberate and documented.
- **[KEEP]** `prereq_ensure_node_mcp`'s soft-fail contract (never
  exits; returns 1 so callers warn + skip) — exactly matches the
  lean-all default where bundles are optional.
- Line 96's `export _PREREQ_APT_UPDATED=true` is redundant with the
  `declare -g` but harmless — not worth touching.

## 8. grafana_shots.py (256 lines) — [KEEP] core + 1 proposal

- **[KEEP]** The security posture (env-only secrets, 0700 dir, 0600
  PNGs, ownership refusal, own-artifact-only cleanup), the cookie
  workaround, the tallest-element scroll measurement, the
  dropped-query ride-out, `browser.close()` in `finally`.
- **[PROPOSE-7 — doc fix]** The comment says "the 44-panel layout
  renders ~4,400px tall" — the dashboard has been **43 panels since
  2b** (writes panel + lifecycle row removed; counted 2026-12-18).
  Update the number. `MIN_RENDERED_HEIGHT = 2000` itself is fine
  (4,400 ≫ 2,000).

## 9. Sourcing-accuracy drift (cross-file doc fixes)

- **[PROPOSE-8]** versions.sh's "Sourced by" header omits
  **03a_opencode.sh** (it sources versions.sh at line 39). Add.
- **[PROPOSE-9]** keys.sh's "Sourced by" header omits
  **bootstrap.sh** (sources keys.sh at line 262). Add.
- models.sh and mcp.sh headers: accurate. skills.sh and prereqs.sh
  make no "Sourced by" claim (nothing to drift); adding one to each
  is optional consistency — include with P8/P9 or skip, no strong
  view.

## Proposed changes — summary

| # | File | Change | Size / risk |
|---|---|---|---|
| P1 | common.sh | document `log_desc`/`log_done` in the header | doc |
| P2 | common.sh | `run_with_spinner`: drop the predictable-path mktemp fallback → fail loudly | LOW |
| P3 | versions.sh + 03a + update.sh | **the fold-in**: `SLIM_VERSION` → versions.sh; simplify `slim_version()`; sed target moves | low — all 3 callers verified |
| P4 | keys.sh | `local attempt` | trivial |
| P5 | models.sh | glm effort comment → low/high/max (council mapping) | doc |
| P6 | skills.sh | `bundle_is_current` reverse check (dest-only files → not current) | low |
| P7 | grafana_shots.py | 44 → 43 panels comment | doc |
| P8 | versions.sh | "Sourced by" += 03a_opencode.sh | doc |
| P9 | keys.sh | "Sourced by" += bootstrap.sh | doc |

## Validation plan (after approval)

1. `bash -n` all helpers + `py_compile` grafana_shots.py.
2. Grep re-audit: no orphaned `SLIM_VERSION` references outside
   versions.sh + its consumers; `slim_version()` callers unchanged.
3. Live: `slim_version "$PWD"` returns 3.0.9 via the new path;
   `03a --dry-run` resolves the plugin version.
4. Full `./scripts/05_validate.sh` — baseline 167/0/3 out of 170.
5. P6 spot-check: plant a stray file in an installed bundle dir →
   `bundle_is_current` reports not-current (then refresh converges).
