# Stage 3b — Codex CLI (dossier)

Status: **IMPLEMENTED — awaiting evidence gate** (decisions 2026-12-15)
Built: 2026-12-15 · branch `opencode-v2` @ `66c5933` (VERSION 2.3.0)
User order (2026-12-15): opencode → **codex** → claude → pi; install-to-test
approved and executed.

## Evidence base

- **Live**: codex-cli **0.177.4** (npm latest at install; no pin — 03b
  installs `@openai/codex` current); `~/.codex/config.toml` (custom
  `litellm_proxy` provider, `wire_api = "responses"`,
  `multi_agent = false`, `[mcp_servers.drawio]` + `[mcp_servers.rea]`
  — written by `rea setup`/04, preserved by 03b); virtual key reused
  (validated against `/v1/responses`).
- **Testing (2026-12-15)**: the 03b install run; functional smoke
  (`codex exec` end-to-end); direct `/v1/responses` probes;
  `LiteLLM_SpendLogs` queries; codex session rollout records; MCP
  isolation tests (`enabled=false`); full validation with the codex
  section lit.

## 1. What the testing established

1. **Install is clean and idempotent**: 0.177.4 installed; the
   existing virtual key validated and reused; config.toml,
   model_catalog.json, and .env all unchanged — a true no-op re-run
   (the config from 2026-11-16 matches template + preserved MCP
   blocks byte-for-byte).
2. **End-to-end works**: `codex exec` → `/v1/responses` → LiteLLM
   bridge → Chat Completions → huawei_maas → `"ok"`. The bridge is
   clean independently: a direct minimal `/v1/responses` probe uses
   **32 input tokens** — no bridge inflation.
3. **The payload finding (measured)**: codex's own base payload is
   **~3.0k tokens**; drawio's 8 tool schemas add **~3.3k**; **REA's
   263 tool schemas add ~195k** — so every codex request carries
   **~201k input tokens**. The provider prompt-cache absorbs the
   identical prefix on warm runs (201,344 of 201,355 cached =
   99.99%; codex's "tokens used" line reports *uncached + output*,
   which is why warm runs print ~14). The **cold start** pays the
   full prefix: the first smoke test billed 199,937 fresh input
   tokens ≈ **$0.28**; warm requests pay ~$0.03/request cache-read
   for the prefix. Isolation proof: with
   `mcp_servers.rea.enabled=false` the payload drops to 6,251
   (drawio only) / 2,989 (none).
4. **`[features].multi_agent` is deprecated in 0.177.4** — warns
   twice per run: it "still controls the V1 fallback"; the new shape
   is `[agents] enabled = false` (same semantics we need: subagent
   tools off, because Huawei MaaS rejects `type: "namespace"`
   tools).
5. **Validation with codex lit**: **186 passed, 0 failed, 1 warning
   out of 187** — 16 new checks pass (TOML parse, MCP headers
   exactly-once, permissions 600, registrations). The baseline no
   longer needs `--skip-codex`.
6. Testing notes: `codex exec` requires `--skip-git-repo-check`
   outside trusted/git dirs; `-c 'mcp_servers={}'` does **not**
   disable servers (table-override no-op) — per-server
   `enabled=false` works; codex reads stdin when non-TTY (use
   `</dev/null` in scripts).

## 2. Items for decision

### 3b-1 [PROPOSE] Keep codex installed

Works end-to-end, latest version, idempotent install, validation
section lit (186/0/1 out of 187). The install-or-not question is
answered by the test: install.

### 3b-2 [PROPOSE] Fix the `multi_agent` deprecation

Template + live config: `[features] multi_agent = false` →
`[agents] enabled = false` (comment updated: MaaS rejects namespace
tools; subagent tools stay off). Removes the double warning on
every codex run. Small, mechanical, same semantics.

### 3b-3 [DECISION — the real trade-off] REA in codex

REA's 263 tool schemas put ~195k tokens in every codex request
(measured, §1.3). Options:

- **(a) Keep as-is** — REA fully available in codex; cost ≈ $0.28
  per cold session + ~$0.03/request prefix cache-read. Negligible if
  codex use is rare; the prefix also lands in the provider cache
  (high cache-read ratio traffic).
- **(b) Disable by default** (recommended) — `enabled = false`
  patched into the codex `[mcp_servers.rea]` block (03b owns codex
  config assembly and already preserves/normalizes MCP blocks);
  payload drops to ~6.3k; REA stays one config line away when
  needed. Registration/skill files untouched; validation still sees
  the header.
- **(c) Unregister rea from codex entirely** — touches the
  `rea setup`/04 orchestration, the 05 validation expectation, and
  REFERENCE; cleanest payload but the largest change surface.

Context: REA's primary use today is via opencode (this session).
The same 263-schema economics will apply to any tool with REA
registered — carried to 3c: verify where/if REA MCP is registered
for Claude Code (its settings.json carries no `mcpServers` key).

### 3b-4 [KEEP] The rest of the codex config

Custom `litellm_proxy` provider + `wire_api = "responses"` (the
v1.89.3 responses-websocket bridge bug rationale — watch-item:
re-verify on future LiteLLM bumps whether the built-in openai
provider works, potentially simplify), model_catalog.json, key
handling, the MCP-block preservation logic in 03b.

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 3b-2 | `configs/codex/config.toml.template` ([agents] block), 03b re-run (live config rewrite), REFERENCE codex section wording |
| 3b-3(b) | `03b_codex.sh` (patch `enabled = false` into the rea block), REFERENCE REA table note, 03b re-run |

Validation: 03b re-run (idempotent); `codex exec` smoke — no
deprecation warnings, payload as decided (§1.3 numbers);
`./scripts/05_validate.sh` full pass without `--skip-codex`
(186/0/1 out of 187); SpendLogs spot-check for the new payload.

## 4. Questions for this gate

1. **3b-1 + 3b-2**: keep codex installed and apply the
   `[agents] enabled = false` deprecation fix?
2. **3b-3**: REA in codex — (a) keep as-is, (b) disable by default
   (recommended), or (c) unregister?

## 5. Gate decisions & implementation record (2026-12-15)

**Decisions (user):**
- **3b-1/3b-2 approved**: keep codex; apply the deprecation fix.
- **3b-3 — user directive (beyond the offered options)**: *"the mcp
  list and the skill list should be added only later in the following
  stages, the scripts for adding skills and mcps will be able to
  install to all coding tools as well as unistall"* — tool installs
  stay **lean**; bundles are a separate later layer; 04 must gain
  per-tool install AND uninstall. Recorded as a stage-4 fold-in
  (plan.md 4b row).

**Implemented:**
- `configs/codex/config.toml.template`: `[features] multi_agent =
  false` → `[agents] enabled = false` (comment updated; same
  semantics — subagent tools off, MaaS rejects namespace tools).
- **Lean codex (live)**: `[mcp_servers.drawio]` + `[mcp_servers.rea]`
  removed from `~/.codex/config.toml`;
  `~/.codex/skills/{drawio,oh-my-coding-maas-gateway}` removed.
  03b re-run → "Config unchanged — skipping write" (template ↔ live
  byte-agreement; idempotency proven).
- **Validator per-tool-optional semantics** (`05_validate.sh`):
  H2/H3 — registered tools are verified (MCP + skill; a registered
  MCP with a missing skill fails as a bundle inconsistency);
  cleanly-absent tools **pass** with an optional-per-tool note.
  H4 — companion skill per-tool optional (the partial-install fail is
  gone: per-tool presence is deliberate). H7 — rea doctor `absent`/
  `missing` states pass (lean); `stale`/broken still fail.
- REFERENCE: codex section (subagent policy, lean bundles note with
  the measured cost context), Agent Tool Bundles section (per-tool
  optional semantics).

**Validation evidence (2026-12-15):**
- `codex exec` smoke: **0 deprecation warnings** (was 2/run);
  payload **2,930 tokens** (was 201,355 — the ~198k MCP-schema tax
  eliminated; codex base ≈ 3k).
- `./scripts/05_validate.sh` (no skips) → **181 passed, 0 failed,
  1 warning out of 182** (the known rea BYO note). Check count
  187→182: bundle checks no longer emit for an unregistered tool —
  the documented check-count bookkeeping drift (4b fold-in).
- rea doctor states: codex `missing` (lean, passes); opencode/pi/
  claude aligned in the validator's PATH-judged environment.
- opencode/pi/claude registrations untouched (verified by H2/H3
  passes for those tools).

## 6. Send-back review: 03b audit + config surface (2026-12-15)

User questions: does 03b properly install and configure? Can the
reasoning effort of both models be configured (from the available
list)? Any features skipped? Default-first, but properly configured.

**Answers (verified empirically on codex 0.177.4):**

1. **03b installs properly**: prereqs (curl/npm/jq/bubblewrap),
   reachability check, npm-latest install, key mint/reuse with live
   validation, idempotent config write (MCP-preserving), catalog copy,
   .env chmod 600. Re-runs are true no-ops (proven repeatedly).
2. **Reasoning effort — YES, configurable**, three routes:
   - **Persistent**: `model_reasoning_effort = "high"` — the documented
     top-level config scalar; verified working (TOML note: it must
     precede table headers; `-c` overrides reject the key with "set the
     key in config.toml").
   - **Per-session**: the `/model` picker (offers the catalog's
     `supported_reasoning_levels`; preselects from the catalog's
     `default_reasoning_level`).
   - The catalog's `default_reasoning_level` alone does **not** set
     request effort (verified: effort stays null) — picker preselect
     only.
   - **glm-5.3**: `[high, low]` — verified end-to-end: the effort
     reaches MaaS through the Responses bridge and differentiates
     thinking depth (measured 24–28 vs 29–37 reasoning tokens, same
     prompt). **deepseek**: no levels (effort `none`); MaaS ignores
     `reasoning_effort` for it (verified: no thinking-depth change).
3. **Features skipped**: `[agents] enabled = false` (deliberate — MaaS
   rejects namespace tools); web_search off (needs an OpenAI backend);
   memories off (default). 249 feature flags total, 87 on by default —
   every default kept except the deliberate `[agents]` disable.
4. **Two real catalog gaps found and fixed** (audited against the
   current codex `ModelInfo` schema, `openai_models.rs`):
   - **`input_modalities` missing** → both models defaulted
     `[text, image]` → glm wrongly vision-capable → pasted images
     inlined → **the upstream 400 reproduced in codex** (the exact 3a
     opencode trap). Fixed: glm `["text"]` (images referenced by path,
     never inlined; `view_image` gated — "you do not support image
     inputs"; shell analysis still possible: verified with an
     unguessable magenta image — no bytes sent, the model decoded the
     pixel via python and answered correctly); deepseek
     `["text", "image"]` (vision verified end-to-end).
   - **`default_reasoning_level` missing** → no advertised default.
     Fixed: `"high"` for glm (picker preselect + intent); the
     request-level default comes from the new
     `model_reasoning_effort = "high"` scalar.
   - **Dead fields removed** (absent from current `ModelInfo`,
     silently ignored): `id`, `max_output_tokens`,
     `supports_reasoning_summaries` (renamed),
     `supports_reasoning_effort` (implied by the levels list),
     `supports_parallel_tool_calls`.
5. **Stale rationale cleaned**: the `wire_api` WebSocket-transport
   comment (v1.89.3 era) — current codex docs: `responses` is the only
   supported value; template + REFERENCE rewritten.

**Implemented**: catalog (input_modalities ×2,
default_reasoning_level, dead fields removed); template
(`model_reasoning_effort` scalar + comment rewrite); REFERENCE
(Reasoning Effort + Image Handling sections, provider rationale,
catalog row).

**Evidence (2026-12-15)**: 03b idempotent ("Config unchanged" on
re-run); glm default effort `high` (turn_context, own session);
deepseek effort ignored (provider-verified); glm+image no 400
(path-referenced, view_image gated); deepseek+image vision works.

6. **TOOLS.md created (user directive, 2026-12-15)**: a root-level
   capability-and-limitation comparison of the stack's coding tools —
   opencode standalone, opencode + slim, and Codex fully populated
   from the verified 3a/3b evidence; Claude Code and Pi as marked
   placeholders that fill in at their stage reviews (3c/3d). Linked
   from REFERENCE.md.
