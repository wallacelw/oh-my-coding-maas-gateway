# Stage 4c — Orchestration scripts + the SKILL.md companion (dossier)

Status: **CLOSED — gate approved 2026-12-18** (after the oracle pass)
Built: 2026-12-18 · branch `opencode-v2` @ `04e8399` (dossier) → `ff611a7` (implementation) → `e2de717` (oracle fixes)
Scope: `scripts/bootstrap.sh` (831), `scripts/update.sh` (721),
`scripts/uninstall.sh` (608), `scripts/install-skill.sh` (119),
`SKILL.md` (352) — 2,631 lines, all read line-by-line. Fold-ins:
`update.sh --no-commit`; the installed-skill dead-links check; the
user-added SKILL.md companion review.

## Evidence base

- **Static**: `bash -n` clean on all four scripts (4b's runs; the
  scripts unchanged since).
- **Cross-reference**: every stale-reference candidate grepped
  (retired env vars, section names, the 4a/4b changes these scripts
  interact with); the P19 credential record's interaction with
  uninstall/update traced; SKILL.md's factual claims checked against
  the current stack (models, panels, script flags, .env layout).

## 1. bootstrap.sh (831 lines) — [KEEP] core + 2 proposals + 1 question

- **[KEEP]** The standalone block (curl|bash → clone → re-exec; the
  existing-install menu with the reset-loss warning; the honest
  dry-run), the flock guard, `run_step`'s AUTO_YES discipline
  (bootstrap's menus are the single interactive surface), the
  placeholder-key fail-fast, the MaaS-key precedence chain, the
  per-step dry-run previews, the summary + next steps + key-rotation
  tip.
- **[PROPOSE-1]** Line 803: the summary's Claude key display reads
  `.env.ANTHROPIC_API_KEY` — **retired in 3c** (03c writes
  `ANTHROPIC_AUTH_TOKEN`; the API_KEY is del()-cleaned from merged
  settings). The "Claude Code key:" line can never print. Fix:
  `.env.ANTHROPIC_AUTH_TOKEN // .env.ANTHROPIC_API_KEY // empty`
  (the fallback keeps old installs displayable).
- **[PROPOSE-2]** Lines 509–513 + 563–566: the scope display says
  bundles are *"default on — confirmed in step 04"* — inaccurate
  twice over: non-interactive runs get no 04 menu (AUTO_YES installs
  with defaults), and under lean-all "default on" is the wrong
  frame. Fix the wording to describe reality (see Q1 for the
  behavior decision).
- **[QUESTION-1]** Under lean-all, should bootstrap's step 04 still
  install all three bundles by default (current behavior — a fresh
  bootstrap install carries REA + drawio), or default to
  companion-only (pass `--no-rea --no-drawio` unless the user opts
  in via a new flag)? **Recommendation: keep the current behavior** —
  bootstrap is the full-install act, Q1 (4b) already settled 04's
  defaults, and `--no-bundles` is the documented opt-out — but the
  lean-all directive's "no tool carries external bundles by default"
  arguably extends to the bootstrap default. Your call.

## 2. update.sh (721 lines) — [KEEP] core + 1 proposal (the fold-in)

- **[KEEP]** The component arrays (tools + infra + the two bundle-pin
  drift rows, never auto-updated), the pi-self routing (pi-managed
  installs can't be npm-updated), the opencode-before-slim ordering +
  the floor guard, the slim method's full pin-bump choreography
  (versions.sh + template + doc seds + commit + 03a re-apply — the
  4a fold-in already moved its targets), the docker method
  (pin → pull → restart → commit), the post-update re-check, the
  bundle refresh, the validation offer.
- **[PROPOSE-3 — the fold-in]** `--no-commit`: a flag that skips the
  two `git commit --only` calls (slim + docker), leaving the repo
  mutations in the working tree for the user to review/commit
  manually. The mutations still happen (the pins must move for the
  stack to be consistent); only the commit is suppressed, with a
  reminder printed (`git status` shows the changed files). Also:
  line 18's header comment still says the slim method bumps
  "03a_opencode.sh" — **stale since 4a** (it's versions.sh); fix.
- **[KEEP — noted]** Lines 709–712 build `--skip-*` args for absent
  tools in the validation offer — redundant with 05's P11 auto-skip
  but explicit and harmless; keep. The `--selftest` harness idea is
  4d scope (the usage-case matrix exercises update paths).

## 3. uninstall.sh (608 lines) — [KEEP] core + 1 proposal + 2 questions

- **[KEEP]** The `--bundles` mode (with its .bak cleanup), the
  interactive menu, the per-tool removal paths (including the v1/v2
  opencode state files and the legacy bashrc blocks), the
  bun/node_modules/pi-node prompted removals, the
  all-agents-global-bundle cleanup with the belt-and-braces shared-dir
  removal, the Docker teardown with the lingering-container fallback
  and port-free wait, the repo self-delete.
- **[PROPOSE-4]** The `--bundles --tool=all` path lacks the
  full-uninstall path's belt-and-braces
  `remove_path ~/.agents/skills/reverse-engineer-anything` (line 526
  is the only site): if the `rea` binary is already gone, `rea
  uninstall` can't clean the shared dir and it orphans. Add the same
  two lines to the `--bundles` all-tools block. (The 4b council
  flagged this as pre-existing; it is in 4c's scope now.)
- **[QUESTION-2]** The P19 interaction: `uninstall.sh --tool=<t>`
  removes the tool's config but its `.env` virtual-key record stays.
  **Recommendation: keep the record** — the LiteLLM key itself
  survives in the DB (only `--docker`/`--all` destroy it), so the
  record enables key reuse across uninstall→reinstall (03x's
  .env-first chain picks it back up), and a record whose key died
  with the volume is self-healing (03x re-mints + re-records).
  Document in REFERENCE. Alternative: clear the record on uninstall
  (tidier, loses the reuse). Your call.
- **[QUESTION-3]** Session-data inconsistency: opencode's removal
  deletes `~/.local/share/opencode` (sessions, storage, the local DB)
  while codex/claude/pi preserve their session data (only configs +
  binaries removed). **Recommendation: prompt for opencode's data dir
  like bun/pi-node** ("Remove opencode session data at
  ~/.local/share/opencode? [y/N]" — default keep, AUTO_YES removes),
  making the four tools consistent and the data loss visible. Your
  call.

## 4. install-skill.sh (119 lines) — [KEEP] everything

Clean: the name validation (path-traversal guard), the URL/path
source resolution with the EXIT-trap cleanup, the detected-agents
gate, the dry-run. The plan's "installed-skill dead links" fold-in is
already mitigated: SKILL.md lines 44–48 document that the installed
copy's relative links point at the repo root, not the install
location, and the key commands are inlined for exactly that reason.
No change.

## 5. SKILL.md (352 lines) — [KEEP] core + 3 proposals

- **[KEEP]** The menu, the six options (health/validation/upgrade/
  uninstall/install-skill/mint-keys), the model-management section
  (matches models.sh's checklist), debug routing, metrics, the spend
  + off-peak verification (the worked examples are correct), the
  recovery table (current — the 06/07 rows were cleaned in 4b), the
  remote-access pointer.
- **[PROPOSE-5]** Lines 240–241: *"this creates 2N deployments per
  model, two per API key — one per format"* — **stale multi-key-era
  wording** (single key since the 1a review). Fix: "2 deployments per
  model (one per format, single key)".
- **[PROPOSE-6]** Line 204: "password recorded in .env as
  LITELLM_UI_PASSWORD, **Proxy Auth section**" — the .env
  restructure renamed the section. Fix: "LiteLLM Gateway section".
- **[PROPOSE-7]** The credential-record note: the companion doesn't
  know the four tool virtual keys now live in .env. Add to Option 6
  (or a short subsection): the .env Coding Tools section is the
  single credential record; re-running the matching 03x re-mints and
  re-records; and a Recovery row: "Tool virtual key invalid (e.g.
  after `--docker` reinstall or master-key rotation) → re-run the
  matching 03x script (re-mints + re-records in .env)".

## Fold-in map (plan → this dossier)

| Plan fold-in | Section | Proposal |
|---|---|---|
| `update.sh --no-commit` | §2 | P3 |
| installed-skill dead links (install-skill side) | §4 | [KEEP — already mitigated by SKILL.md 44–48] |
| SKILL.md companion review (user-added) | §5 | P5/P6/P7 |

## Proposed changes — summary

| # | File(s) | Change | Size / risk |
|---|---|---|---|
| P1 | bootstrap | Claude key display reads ANTHROPIC_AUTH_TOKEN | trivial |
| P2 | bootstrap | bundle-scope wording matches reality (+ Q1 outcome) | doc |
| P3 | update | **--no-commit** (skip the two commits, print the reminder) + stale header (03a → versions.sh) | low |
| P4 | uninstall | --bundles all-tools gains the shared-dir belt-and-braces | trivial |
| P5 | SKILL.md | "2N deployments, two per API key" → single-key reality | doc |
| P6 | SKILL.md | "Proxy Auth section" → "LiteLLM Gateway section" | doc |
| P7 | SKILL.md | the credential-record note + the Recovery row | doc |

**Questions for the gate:**
- **Q1** — bootstrap's step-04 bundle default: keep installing all
  (recommended) or companion-only default with opt-in?
- **Q2** — uninstall + the .env key records: keep for reuse
  (recommended) or clear on uninstall?
- **Q3** — opencode session data on uninstall: prompt with
  keep-default like bun (recommended) or keep the silent full
  removal?

## Validation plan (after approval)

1. `bash -n` all touched scripts.
2. P1 live: a bootstrap `--dry-run` (no side effects) + a direct
   jq probe of the summary expression against the live settings.json.
3. P3 live: `update.sh --check` (table renders); a `--dry-run` with
   `--no-commit` semantics verified by inspection (dry-run never
   commits anyway — the flag's real path is code-reviewed).
4. P4: `uninstall.sh --bundles --tool=all --dry-run` shows the
   shared-dir line.
5. SKILL.md: every factual claim re-checked (models, flags, sections,
   counts) — the 05 full run unchanged (185 checks, 0 failures).
6. Docs sync: INSTALLATION/REFERENCE rows for --no-commit + the
   uninstall record note (Q2) + the bootstrap wording (P2).
