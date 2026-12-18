# Stage 3d — Pi Agent (dossier)

Status: **CLOSED — gate approved 2026-12-18** (decisions 2026-12-17/18)
Built: 2026-12-16 · branch `opencode-v2` @ `2c026ec` (VERSION 2.3.0)
User order: opencode → codex → claude → **pi** (the last tool).

## Evidence base

- **Live**: pi **1.4.0**; `models.json` — the LiteLLM provider
  (`openai-completions`, both models, contextWindow/maxTokens only —
  **no `input` modality, no `reasoning` flag**); `settings.json` —
  **stale `defaultModel: "deepseek-v3.2"`** (no longer exists);
  `mcp.json` — drawio + rea; skills dir present.
- **Local testing (2026-12-16)**: functional smoke, payload
  measurement, CLI survey.
- **Research (2026-12-16)**: the official repo/docs/changelog
  (earendil-works/pi — the plan's "1.6.0 latest" was wrong),
  models-configuration/settings/mcp docs, the compat-knob catalog.

## 1. What the research and testing established

1. **End-to-end works**: `pi -p` → gateway → `"ok"` (on glm — the
   stale defaultModel fell back gracefully).
2. **Payload is the leanest of all four tools**: ~**2.5k prompt
   tokens** — pi's MCP **codemode exposure** does not inline tool
   schemas (vs codex ~195k with rea; claude ~3.2k compact). The
   lean-bundle question does not apply; the default exposure is
   the best token profile.
3. **Version: latest is 1.10.0 (2026-12-11), not 1.6.0** — our
   1.4.0 is six minors behind. The gap contains
   gateway-relevant fixes: **LiteLLM `ContextWindowExceededError`
   recognition (1.5.0)**, **non-OpenAI OpenAI-compatible providers
   get the `system` role (1.6.0)** — directly relevant to LiteLLM
   serving glm/deepseek, **gateway `upstream SSE stream failed`
   errors retried (1.8.0)**, DeepSeek prompt/param fixes (1.7.0).
   Breaking changes in the range are extension/SDK-facing, not
   gateway.
4. **pi HAS the modality declaration** (`input: ["text"] |
   ["text","image"]` per model) — and our models.json declares
   none: **deepseek is currently text-only BY DEFAULT** (pi's
   default is `["text"]`), so pasted images in deepseek sessions
   are silently replaced with a placeholder instead of reaching
   the vision model. glm is correctly text-only by the same
   default (accidentally right). pi's text-only behavior is
   graceful (placeholder + TUI-only warning; no 400 — the best
   image handling of the four tools once declared).
5. **`reasoning: true` is missing on both models** — without it
   pi's thinking control (`/thinking` levels off..max,
   `defaultThinkingLevel: "medium"`, `--model id:level`) is
   unavailable. Both models are in the gateway's
   REASONING_MODELS catalog.
6. **Capabilities (all default-off, by design)**: subagents —
   **not built in** (third-party extensions; the README: pi
   "skips features like sub-agents"); web search — **not built
   in** (the `pi-web-access` extension + provider keys);
   compaction — built in, default on; skills — built in, loaded
   on demand.
7. **Compat knobs exist** (`thinkingFormat`, `supportsReasoningEffort`,
   `requiresToolsWithToolHistory` — "needed by some proxies in
   front of Anthropic, such as older LiteLLM versions", etc.) —
   the docs explicitly warn against enabling them speculatively:
   "Confirm the request fields and response behavior against the
   actual server." None needed today (the smoke works).
8. **The stale defaultModel**: `settings.json` carries
   `deepseek-v3.2` — a model that no longer exists. Harmless
   (graceful fallback observed) but config debt.

## 2. Items for decision

### 3d-1 [PROPOSE] Upgrade 1.4.0 → 1.10.0

Six minors behind; the gap contains the LiteLLM-overflow fix, the
non-OpenAI system-role fix, and the SSE-retry fix — all directly
relevant to this gateway. Via `pi update`.

### 3d-2 [PROPOSE] The models.json completion (03d generator)

Extend the 03d model-entry generation with the two capability
declarations, sourced from the existing catalog lists:
- `input`: `["text", "image"]` for VISION_MODELS (deepseek —
  fixes the silent image placeholdering), `["text"]` otherwise
  (glm — explicit, no longer accidentally right).
- `reasoning: true` for REASONING_MODELS (both) — enables pi's
  thinking control.
No compat knobs (per the docs' own warning).

### 3d-2b [PROPOSE] Fix the stale defaultModel

`settings.json` `defaultModel: "deepseek-v3.2"` → `"glm-5.3"`
(a live fix; settings.json is pi's/user state — 03d does not
manage it, by design).

### 3d-3 [KEEP] Everything else at defaults

Subagents off (not built in), web search off (extension),
MCP codemode exposure (measured lean), compaction on, skills on,
compat knobs unset, `defaultThinkingLevel: "medium"`.

### 3d-4 [PROPOSE] Fill the TOOLS.md Pi section

Completing the five-tool comparison (fold-in recorded in plan.md).

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 3d-1 | `pi update` → 1.10.0; smoke re-run |
| 3d-2 | `03d_pi.sh` (the models array generator), 03d re-run |
| 3d-2b | live `settings.json` edit |
| 3d-4 | TOOLS.md Pi section + matrix column; REFERENCE Pi section sync |

Validation: 03d re-run (idempotent); `pi -p` smoke; the modality
check (an image in a deepseek session reaches the model; glm gets
the placeholder); thinking control present (`/thinking` or the
`:level` suffix); `./scripts/05_validate.sh` full pass.

## 4. Questions for this gate

1. **3d-1**: approve the 1.10.0 upgrade?
2. **3d-2 + 3d-2b + 3d-4**: apply the models.json completion
   (input + reasoning via the 03d generator), fix the stale
   defaultModel, and fill the TOOLS.md section?

## 5. Implementation record & verification (2026-12-17)

**Implemented (all approved items):**

- **3d-1**: pi 1.4.0 → **1.10.0** (`pi update pi`).
- **3d-2**: `03d_pi.sh` — the models array generator now emits the
  capability declarations from the catalog lists: `input`
  (`["text","image"]` for VISION_MODELS, `["text"]` otherwise) +
  `reasoning: true` (REASONING_MODELS). 03d re-run; idempotent.
- **3d-2b**: the stale `defaultModel: "deepseek-v3.2"` →
  `"glm-5.3"` (live settings.json — pi's own file, not managed by
  03d by design).
- **3d-4**: TOOLS.md Pi section + the fifth matrix column — **the
  five-tool comparison is complete**; REFERENCE Pi section synced
  (capability declarations, Thinking Levels, Image Handling).

**A finding during verification (fixed)**: pi 1.10.0 sends
`reasoning_effort` (the `reasoning: true` declaration working as
intended) with its default **medium** level — which MaaS rejects
for glm ("reasoning_effort must be [low, high, max]") → 400 on
every request. Fixed: `defaultThinkingLevel: "high"` in
settings.json (the gateway's glm standard; deepseek ignores the
field). Verified: smoke ok.

**Verification battery (2026-12-17):**

- Smoke: `"ok"` ✓ (with the fixed default level)
- Image → deepseek: "Magenta" via the declared vision ✓
- Image → glm: **no 400** — the placeholder kept the bytes out of
  the request, and **glm analyzed the file via bash + PIL**
  (session-log-proven tool call — the same computational analysis
  as codex's glm; the best image handling of the four tools)
- Thinking control: the `:high` suffix accepted ✓
- 03d idempotent ✓; full validation **180/0/2 out of 182** ✓

## 6. Council review of the whole stage (2026-12-17/18)

The owner directed a council review of every tool implementation and
the MaaS capabilities against the official documentation, with doubts
consolidated for owner validation. Three seats (gateway/MaaS;
opencode+slim+codex; claude+pi) + synthesis; the seats' websearch was
429-rate-limited, so the orchestrator's direct fetches (both MaaS
model-call pages, the Claude Code config docs, the codex reference,
and post-review the pi.dev schemas) discharged the doc-verification.

**Findings and resolutions:**

- **HIGH (beta-D1, fixed)**: the codex update lock was silently not
  enforced — `check_for_update_on_startup = false` sat after the
  `[model_providers]` header (TOML parsed it as a provider key; the
  exact trap the 3b dossier documented). Moved to the root section;
  live config regenerated and verified.
- **The official effort mapping (fixed everywhere)**: model-call-021
  confirms glm `low`=lightweight / `high`=enhanced / `max`=deep,
  **default max** — identical on both endpoints; the 1a-era
  "low=enhanced, high=deep" was wrong. The stale two-level text
  synced (codex template, REFERENCE, TOOLS.md).
- **Owner decisions (2026-12-18, all approved)**:
  1. **Effort default: keep `high`** (= enhanced) as the deliberate,
     documented deviation from MaaS's `max` default (deeper thinking
     spends more reasoning tokens) — noted in REFERENCE/TOOLS.
  2. **gamma-P1 fixed**: `03d` now writes/merges `settings.json`
     (`defaultModel: glm-5.3` + `defaultThinkingLevel: high`) — a
     fresh install no longer 400s on every glm request; idempotent,
     user keys preserved.
  3. **beta-Q6: keep the explorer plugin-default MCPs**
     `[context7, gh_grep]` — documented as the lean-all carve-out
     (plugin-internal tools, not external registrations).
  4. **gamma-P2 fixed + the pi schema pass**: the pi.dev 1.10.0
     schemas fetched (closing D5/D6/D8 — the models/settings shapes
     verified, `cost` in **USD per million tokens**); `03d` now emits
     the `cost` block per model (glm 1.4/4.4/0.26/0; deepseek
     0.3/1.2/0.006/0 — cacheWrite 0 because MaaS bills writes as
     ordinary input; time-based off-peak is not expressible in pi's
     schema, peak rates used).
- **Resolved doubts**: `cache_control_ttl` is a real 1.113.2
  model_info field (installed-source verified); chat-completions on
  the claude-* deployments 404s cleanly (documented — the
  supported_endpoints entry is opt-in-shape only); deepseek's
  anthropic effort set is none/low/high/max (high or max = deep);
  ap-southeast-1 = CN-Hong Kong (documented); the "~2,048" cache
  minimum stays approximate (bracketed 2,021-fail / 3,268-success);
  the `wire_api` "only supported value" comment is correct per the
  current codex reference.
- **Folded into 4b**: validator asserts for the pi declarations
  (input/reasoning per model, the settings keys).
