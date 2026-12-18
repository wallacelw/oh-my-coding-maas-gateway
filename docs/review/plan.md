# Pre-merge component review — master plan

The `opencode-v2` branch (VERSION 2.1.1, commit 8036911) is complete and
validated, but the merge to `main` is deliberately held. First every
component is reviewed and upgraded, and the scripts are re-proven across
their usage cases. The user reviews and gates each phase manually; nothing
merges until every gate has passed.

This file is the single source of truth for the effort. The gate log at the
bottom records every decision as phases pass.

## Gate rhythm — every phase, same loop

1. **DOSSIER** — evidence gathered: current state, upstream diff, audit
   findings. Every item tagged `[KEEP]` / `[PROPOSE]` / `[QUESTION]`.
   Committed as `docs/review/stage-N/<phase>-<slug>.md`.
2. **REVIEW** — the user walks the dossier and decides per item:
   accept / change / reject.
3. **IMPLEMENT** — only approved items are applied.
4. **VALIDATE** — evidence produced: exact commands, exit codes, output.
5. **GATE** — the user reviews the evidence and approves the next phase, or
   sends the phase back.

## Git and version policy

- Dossier commits when built; implementation commits after its gate passes.
- One version bump closes each stage (PATCH for fixes/pins, MINOR when a
  stage adds features). Dossier-only commits ride inside the stage batch.
- The live box runs the branch, so implementations are validated against the
  running stack where applicable; destructive cases (fresh install, uninstall
  matrix) run sandboxed in Stage 4.
- Validation baseline: `./scripts/05_validate.sh --skip-codex` (codex absent
  on this box — its install decision is Phase 3c).

## Stage 1 — LiteLLM + data layer

| Phase | Dossier | Scope | Starting points / fold-ins |
|---|---|---|---|
| 1a | `stage-1/1a-deployments.md` | All 12 deployments (2 models × 3 keys × 2 formats): rpm/tpm vs Huawei's real per-key limits, context/output caps, OpenAI + Anthropic formats, key rotation | rpm:100 / tpm:2M per key — verify against Huawei's actual limits. Fold-ins: `use_chat_completions_api` code-vs-comment fix (02:221); pricing-drift detector proposal (models.sh vs upstream cost map). |
| 1b | `stage-1/1b-load-balancing.md` | `usage-based-routing-v2` vs alternatives (simple-shuffle, least-busy, latency-based); retries, cooldowns, fallbacks; per-worker placement caveat | LiteLLM docs recommend simple-shuffle for perf; we chose usage-based — re-justify or switch. |
| 1c | `stage-1/1c-ui-info.md` | Admin UI model display: logo, provider, pricing resolution for custom-named deployments with `huawei_maas/*` upstreams; what `model_info` can set | Custom names may show generic icons — fixable or acceptable? |
| 1d | `stage-1/1d-postgres.md` | Postgres 16-alpine (17/18 exist), pool limits, migration posture, backup policy, LiteLLM DB-sizing guidance | Major upgrade = data migration — likely stay on 16, but review. |
| 1e | `stage-1/1e-redis.md` | Redis: not deployed. What LiteLLM features want it (caching, auth cache, coordination, alerting); single-instance tradeoffs | Add-or-not is a user decision. |
| 1f | `stage-1/1f-features.md` | Features to explore: spend alerting, `proxy_batch_write_at`, `trusted_proxy_ranges`, `disable_error_logs`, request timeout, Rust `/v1/messages` fast-path, `/model/deprecations` | We upgraded the engine but drive it like v1.109. |
| 1g | `stage-1/1g-version.md` | LiteLLM v1.113.1 → v1.113.2 | Patch bump, low risk. |

## Stage 2 — Prometheus + Grafana

| Phase | Dossier | Scope | Starting points / fold-ins |
|---|---|---|---|
| 2a | `stage-2/2a-prometheus.md` | Prometheus v3.16.0 → v3.17.0; scrape config, retention, recording rules (none today — worth some?) | — |
| 2b | `stage-2/2b-grafana-dashboard.md` | Grafana 13.3.1 → v13.4.0; full dashboard audit: current panels vs the complete LiteLLM metric inventory | Missing candidates: per-key spend, latency histograms, error rates, cache metrics beyond the one panel. |
| 2c | `stage-2/2c-exploration-ux.md` | Exploration UX: dashboard variables, drill-downs, whether a second dashboard (per-tool spend) earns its keep | — |

## Stage 3 — Coding tools (one by one)

| Phase | Dossier | Scope | Starting points / fold-ins |
|---|---|---|---|
| 3a | `stage-3/3a-opencode-slim.md` | opencode 2.5.1 (current) + slim 3.0.8 → 3.0.9; config/preset review; unadopted v2 features (automations, worktrees, Code Mode, SDK) | Fold-ins: REFERENCE `lsp` wording fix; slim 3.0.9 bump; installed-skill dead links (SKILL.md side); websearch provider-agnostic conditional; slim installer `lsp:true` re-add quirk. **Deferred from 2b (2026-12-15): image-to-text-model handling** — opencode passes image attachments to text-only models (glm-5.3) and lets the API 400 ("unsupported content type: 'image_url'"); decide client-side guard/documentation here (config layers all verified correct in the 2b dossier). |
| 3b | `stage-3/3b-codex.md` | Codex: not installed — install-or-not decision; config template + `/v1/responses` bridge review | Installing would also un-`--skip-codex` the validation baseline. **User order (2026-12-15): opencode → codex → claude → pi** — install-to-test approved. |
| 3c | `stage-3/3c-claude-code.md` | Claude Code 2.1.326 → 2.1.331+; env/settings review; gateway-compat findings | Carried from 3a: compatibility.cacheFormat / thinking-signature notes. Fill the TOOLS.md Claude Code section. |
| 3d | `stage-3/3d-pi.md` | pi 1.4.0 → 1.6.0; models.json, compat knobs, LiteLLM-specific fixes | Fill the TOOLS.md Pi section. **Stage-3 close after this gate: VERSION bump + CHANGELOG entry covering 3a–3d** (the established per-stage rhythm — made explicit per user request). |

## Stage 4 — Scripts end-to-end

| Phase | Dossier | Scope | Starting points / fold-ins |
|---|---|---|---|
| 4a | `stage-4/4a-helpers.md` | Helpers line-by-line: common, keys, mcp, models, versions, prereqs, skills, grafana_shots | Fold-in: single versions manifest (fold SLIM_VERSION / OPENCODE_MIN_VERSION / bundle pins into one consumed-everywhere source). |
| 4b | `stage-4/4b-numbered-scripts.md` | Numbered scripts: 01–07, 03a–03d | Fold-ins: kill `grep -A 20` distance checks (05:525,546 — emit a machine-readable manifest or parse the YAML); migration-jq unit test (03a:244-276); 02 `stat -c` vs shared `file_perms` helper; **validator skip semantics** (user-raised 2026-12-12: absent components currently FAIL unless `--skip-*` is passed — consider auto-detect → warn+skip; also review the check-count bookkeeping drift across phases); **04 per-tool install/uninstall rework** (user directive 2026-12-15: the scripts for adding skills and MCPs must install AND uninstall them for all coding tools; tool installs stay lean, bundles added later on demand); **claude-* passthrough drift check** (2026-12-16: 05 should verify the claude-* deployments carry `supported_endpoints` with `/v1/messages` + `cache_control_ttl: true` — the keys that enable Claude Code prompt caching; a silent regression would restore full-price billing); **bundle-absent gates** (2026-12-17: with the lean-all default, H2/H3's "bundle not installed" warns fire on every run for the normal state — rework to pass-with-note like the per-tool lines) |
| 4c | `stage-4/4c-orchestration.md` | bootstrap, update, uninstall, install-skill | Fold-ins: `update.sh --no-commit` (separate binary updates from repo mutation); installed-skill dead links (install-skill.sh side). |
| 4d | `stage-4/4d-usage-cases.md` | Usage-case matrix: fresh install (sandboxed), idempotent re-run, per-component update, `git pull` + update (the real merge scenario from main's 1.36.4), full uninstall, per-tool uninstall, dry-run, interactive vs non-interactive, `--skip` flags | Fold-in: `update.sh --selftest` harness so update paths get exercised without waiting for upstream releases. |

## Pin snapshot (baseline at plan time — re-verify at dossier build)

| Component | Branch pin | Upstream at plan time |
|---|---|---|
| LiteLLM | v1.113.1 | v1.113.2 |
| Postgres | 16-alpine (16.16 running) | 17 / 18 exist |
| Prometheus | v3.16.0 | v3.17.0 |
| Grafana | 13.3.1 | v13.4.0 |
| opencode | 2.5.1 (floor 2.3.0) | 2.5.1 (current) |
| slim | 3.0.8 | 3.0.9 |
| Claude Code | 2.1.326 | 2.1.331+ |
| Codex | not installed | 0.172+ |
| pi | 1.4.0 | 1.6.0 |

## Terminal — final gate

After Stage 4's gate: one full validation pass
(`./scripts/05_validate.sh`, codex check included if 3c installed it),
the complete gate log reviewed, then the merge gate: merge `opencode-v2` →
`main`, push, and cut the release.

**Status (2026-12-18)**: the validation passed (184–185/0 out of 185),
the complete gate log reviewed (all 18 phases approved, stages 1–4
closed at 2.2.0/2.3.0/2.4.0/2.5.0), and the merge was held by the
user for **stage 5** (the testing mechanism + the documentation
review — `stage-5/5-testing-docs.md`). The dossiers of the completed
stages are archived under `archive/stage-N/`; this file's gate log is
the canonical summary of the effort.

## Gate log

| Phase | Dossier committed | Decisions | Implemented | Validated | Gate |
|---|---|---|---|---|---|
| 1a | ✓ `archive/stage-1/1a-deployments.md` | ✓ 2026-12-12 (1 key, full pool per deployment, all small fixes, drift detector now; router params → 1b) | ✓ 9187003 | ✓ 169/0/1 out of 170 | ✓ approved 2026-12-12 |
| 1b | ✓ `archive/stage-1/1b-load-balancing.md` | ✓ 2026-12-12 (simple-shuffle; policy removed, cooldown 5, retries 2; no fallbacks; doc fixes) | ✓ 0951f1f | ✓ 168/0/1 out of 169 + burst re-test 8×200 | ✓ approved 2026-12-12 |
| 1c | ✓ `archive/stage-1/1c-ui-info.md` | ✓ 2026-12-12 (logo_url all 4; accept prefix text; document password gate) | ✓ 9a1c871 | ✓ 168/0/1 + visual verify 4× Huawei logo | ✓ approved 2026-12-12 |
| 1d | ✓ `archive/stage-1/1d-postgres.md` | ✓ 2026-12-12 (30d retention; slim+error-log package; pin 16.16-alpine3.25; reclaim + dump deleted) | ✓ 9952464 | ✓ DB 2628→485 MB; new rows 2.6 KB no model_map; 168/0/1 | ✓ approved 2026-12-12 |
| 1e | ✓ `archive/stage-1/1e-redis.md` | ✓ 2026-12-12 (no Redis; note added; no response caching) | ✓ 6193d4b | ✓ 168/0/1 (docs-only) | ✓ approved 2026-12-12 |
| 1f | ✓ `archive/stage-1/1f-features.md` | ✓ 2026-12-12 (alerting skipped; hardening bundle; 3 skips confirmed) | ✓ 66c3171 | ✓ 169/0/1 out of 170; JSON logs live | ✓ approved 2026-12-12 |
| 1g | ✓ `archive/stage-1/1g-version.md` | ✓ 2026-12-14 (bump approved; stage close 2.2.0) | ✓ | ✓ v1.113.2 healthy; drift re-proven; 169/0/1; smoke 200 | ✓ approved 2026-12-14 — **Stage 1 CLOSED** |
| 2a | ✓ `archive/stage-2/2a-prometheus.md` | ✓ 2026-12-14 (v3.17.0; flag removed; rules → 2b) | ✓ 41b795c | ✓ v3.17.0 healthy; /-/reload 403; 169/0/1 | ✓ approved 2026-12-14 |
| 2b | ✓ `archive/stage-2/2b-grafana-dashboard.md` | ✓ 2026-12-15 (v13.4.0; no rules; 22-expr exclusion; cache panels fixed; writes panel + lifecycle row removed on send-back; image-400 deferred to 3a) | ✓ 0b55b0a | ✓ 43 panels live; ratio 91.9%/78.5%; 169/0/1 | ✓ approved 2026-12-15 |
| 2c | ✓ `archive/stage-2/2c-exploration-ux.md` | ✓ 2026-12-15 (adhoc filter; REFERENCE section; 2nd dashboard deferred) | ✓ | ✓ adhoc live; 169/0/1 | ✓ approved 2026-12-15 — **Stage 2 CLOSED** |
| 3a | ✓ `archive/stage-3/3a-opencode-slim.md` | ✓ 2026-12-15 (slim 3.0.9; host-side image fix: glm modalities + subagent_depth; config debt cleaned; lsp true; tinyfish kept; defaults + watch-item research; backgroundJobs review) | ✓ 61ced71 + a6edc1c | ✓ doctor clean; plugin @3.0.9 live; T1–T7 user-verified; 169/0/1 | ✓ approved 2026-12-15 |
| 3b | ✓ `archive/stage-3/3b-codex.md` | ✓ 2026-12-15 (codex 0.177.4 installed; `[agents] enabled=false` fix; **lean codex per user directive** — MCP/skill registrations removed, added later via 04; validator per-tool-optional semantics H2/H3/H4/H7; **send-back review**: catalog `input_modalities` (glm text-only — the 400 reproduced in codex, then fixed), `default_reasoning_level` + `model_reasoning_effort = "high"`, dead ModelInfo fields removed, wire_api rationale cleaned; **TOOLS.md** comparison doc created — opencode/codex verified, claude/pi placeholders) | ✓ | ✓ smoke 0 warnings, payload 2,930 (was 201,355); glm effort=high verified end-to-end; deepseek effort provider-ignored; 181/0/1 out of 182 | ✓ approved 2026-12-15 |
| 3c | ✓ `archive/stage-3/3c-claude-code.md` | ✓ 2026-12-16 (claude 2.1.347 + `DISABLE_AUTOUPDATER=1`; anchor `sonnet-5-5[1m]`; `ANTHROPIC_AUTH_TOKEN`; deprecated env removed; architecture review — claude-* + native endpoint confirmed, official MaaS docs folded in; **council-reviewed cache falsification + the passthrough fix adopted**: `custom_openai/` + `supported_endpoints` + `cache_control_ttl` — warm requests ~5× cheaper; picker cleaned: `availableModels` + `replaceBuiltInOptions` (user TUI-verified); auto-mode-disabled documented; TOOLS.md claude section filled) | ✓ | ✓ smoke clean; cold-pair 4,096/4,110 cache read; live `claude -p` at cache-read price; 180/0/2 out of 182 | ✓ approved 2026-12-16 |
| 3d | ✓ `archive/stage-3/3d-pi.md` | ✓ 2026-12-18 (pi 1.4.0 → **1.10.0** — LiteLLM fixes; models.json capability declarations: `input` from VISION_MODELS + `reasoning` from REASONING_MODELS via the 03d generator; stale defaultModel fixed; `defaultThinkingLevel: high` — pi's medium default 400s on MaaS; 03d now writes settings.json + the cost block (pi schema verified); TOOLS.md Pi section + the **five-tool comparison standardized**; **council doc review** — the codex update-lock TOML bug fixed, the official effort mapping corrected everywhere, four owner decisions implemented) | ✓ | ✓ smoke ok; deepseek vision verified; glm placeholder + bash-analysis session-log-proven; 167/0/3 out of 170 (the lean-all count) | ✓ approved 2026-12-18 — **Stage 3 CLOSED** |
| 4a | ✓ `archive/stage-4/4a-helpers.md` | ✓ 2026-12-18 (all 9 proposals: **the versions-manifest fold-in** — SLIM_VERSION → versions.sh, slim_version() one-liner, update.sh sed+commit moved; run_with_spinner mktemp fallback dropped; `local attempt`; bundle_is_current dest→src reverse check; doc fixes — glm effort comment → council mapping, 44→43 panels, sourced-by lists, log_desc/log_done header) | ✓ a9869c7 | ✓ bash -n + py_compile clean; slim_version live 3.0.9; 03a --dry-run resolves; P6 3-case spot-check; oracle H1 (commit --only list) + M1/M2/L1 fixed; 167/0/3 out of 170 | ✓ approved 2026-12-18 |
| 4b | ✓ `archive/stage-4/4b-numbered-scripts.md` (rev 2 — the user adjustments) | ✓ 2026-12-18 (16 proposals: **07 + grafana_shots removed** (dashboard validation = the user, in Grafana); **06 removed** (DB = reproducible state; manual pg_dump one-liner in docs); **the .env credential record** — one organized file, the four tool virtual keys IN .env, 03x record via update_env_var, .env-first reuse, 01 preserves, 05 record+G3-consistency checks; **04 --remove** (per-tool per-bundle, --purge, [none]-default menu); 05 hardening — deployment_block replaces grep -A 20, claude-* passthrough drift checks, pi declaration asserts, absent-bundle pass-with-note, absent-tool auto-skip, CHECKS-array counts; 03a --selftest 7 fixtures; file_perms promotion; 03b/03d perm-on-unchanged; Q1 all-3 menu default, Q2 note+skip) + **the oracle pass** (0 HIGH; dry-run hypothetical, missing-.env failure, G-guard, pretty merge, arg errors, top-level-key stop, reuse-chain rows) + **the council review** (3 seats + synthesis, unanimous no-HIGH; M1 unregister re-verify, M2 ON_ERROR_STOP, M3 sk- format check per user decision, M4 same-state count reconciliation 169→185=+17−1, M5 lifecycle docs, LM1, F1–F9; D1–D10 deferred) | ✓ 79ea2ff + 3d692d6 | ✓ 03a --selftest 7/7; P5 live round-trip (install drawio→pi → remove → clean); P11 spot-check (pi hidden → skip, exit 0); P19 live (4 keys recorded, .env-first reuse proven); orphan sweep clean; **185 checks, 0 failures** (the transient health probe the only warn); same-state count reconciliation exact | ✓ approved 2026-12-18 |
| 4c | ✓ `archive/stage-4/4c-orchestration.md` | ✓ 2026-12-18 (7 proposals + 3 question outcomes: P1 bootstrap's Claude-key summary reads AUTH_TOKEN (dead since 3c); P3 THE FOLD-IN update.sh --no-commit + the stale 03a→versions.sh header; P4 --bundles all-tools shared-dir belt-and-braces; P2 lean-all-accurate scope wording; Q1 keep bootstrap's bundle defaults; Q2 .env records preserved for reinstall reuse (documented); Q3 opencode session data prompted like bun (kept by default); P5-P7 SKILL.md — single-key deployment wording, the renamed .env section, the credential-record note + Recovery row; install-skill clean, dead-links fold-in already mitigated) + **the oracle pass** (H1: --yes sets SKIP_CONFIRM not AUTO_YES — the four removal gates never fired standalone; all fixed; M1 INSTALLATION's second Proxy-Auth straggler; M2 README's multi-key tagline; L1-L3) | ✓ ff611a7 + e2de717 | ✓ bash -n clean; P1 jq-probe finds the live key; P4 dry-run shows the shared-dir line; the four --yes gates verified; update --check renders (litellm 1.114.0 + 3 updates pending = post-merge material); 184/0/1 out of 185 | ✓ approved 2026-12-18 |
| 4d | ✓ `archive/stage-4/4d-usage-cases.md` | ✓ 2026-12-18 (the execution matrix — 9 cases: **U1 fresh @main 1.36.4 in a DinD sandbox** (6 runs); **U2 the real merge scenario** — the branch upgrade over the 1.36.4 state, .env preservation exact, 4 VKs recorded, **201/0/2 of 203 validated inside the sandbox**; **U3 full uninstall** (6 runs, clean post-state); U4 idempotent re-run (keys reused from .env); U5 the update machinery + **the --selftest fold-in** (15 fixtures); U6-U9 per-tool previews/dry-runs/pty-interactive/--skip flags. **4 real defects found+fixed**: prereq_ensure_docker on systemd-less boxes (741feec); the db healthcheck start_period (311fe0c); 01_env's missing --dry-run (896d880); **opencode 2.6.4's string-shaped plugin entries broke the slim pin check — any fresh install at HEAD failed it** (9a3485d+efa32c1; key evidence for the pending 2.6.4 update review). The DinD pattern recorded (volume + cgroupns=host + ~8GB disk). 4 pending updates recorded as post-merge follow-ups) + **the oracle pass** (0 HIGH; M1 dry-run purity, M2 impostor guard, M3 doc rows, L1 dockerd diagnostics, L2 fall-through settle, L3 wording — all fixed; M4 deferred to the stage close) | ✓ 896d880 + 741feec + 311fe0c + 9a3485d + efa32c1 + cfe5c43 | ✓ all 9 cases PASS; the lifecycle green (U1=0 U2=0 U3=0); selftest 15/15; the six-case plugin-check verification; live 184/0/1 out of 185 | ✓ approved 2026-12-18 — **Stage 4 CLOSED** |
| 5 | ✓ `stage-5/5-testing-docs.md` | ✓ 2026-12-18 (the user-directed pre-merge additions: **Part A** — testing/ as a permanent asset: sandbox-lifecycle.sh (the generalized DinD lifecycle, --from/--to/--tools/--keep) + README.md (the three testing layers + the nine best practices earned by real 4d failures + the track record); **Part B** — the docs review + cleaning: all seven docs reviewed against 2.5.0 (the staleness sweep + the explorer's fresh-eyes pass — 9 findings fixed: the README multi-key-era claims, the 44→43 panel count, six archive-path stragglers, the nonexistent configs/claude-code/ line, the virtual-keys header contradiction, the Admin-UI auth wording, the 05 section list's missing G, the TOOLS.md opencode version note, the AGENTS.md structure completing docs/ + TOOLS.md); **the docs/review archive** (option b, user-approved: 19 dossiers → archive/stage-N/, plan.md the canonical summary with the terminal note); the terminal updates (TOOLS.md status, the deepwork close, README's doc map gaining TOOLS + testing)) | ✓ 79ecbab + 45bc699 | ✓ bash -n + --help; the re-sweep clean; all archive links resolve; the full 05 unchanged (184/0/1); **the scoped lifecycle smoke run green from testing/'s new home** (U1=0 U2=0 U3=0; the scoped validation 68/0/1 of 69 with the tool sections correctly auto-skipped) | pending the user gate | → ✓ approved 2026-12-19 — **Stage 5 CLOSED — the effort complete; the merge gate approved** |
