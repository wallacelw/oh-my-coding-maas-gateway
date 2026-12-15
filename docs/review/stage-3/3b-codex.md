# Stage 3b — Codex CLI (dossier)

Status: **FOR REVIEW** — gate 3b
Built: 2026-12-15 · branch `opencode-v2` @ `9d0db56` (VERSION 2.3.0)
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
