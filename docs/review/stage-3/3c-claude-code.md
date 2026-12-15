# Stage 3c — Claude Code (dossier)

Status: **FOR REVIEW** — gate 3c
Built: 2026-12-15 · branch `opencode-v2` @ `cf26a01` (VERSION 2.3.0)
User order: opencode → codex → **claude** → pi.

## Evidence base

- **Live**: claude **2.1.330** (npm-global; vendor auto-updater moved it
  2.1.326 → 2.1.330 on 2026-11-23 — auto-updates enabled, channel
  `latest`); `~/.claude/settings.json` (env block, `modelOverrides`
  `[1m]` anchors, `modelPicker` with `behavesAs`); `~/.claude.json`
  (`autoInstallIdeExtension: false`, `.mcpServers`: drawio + rea);
  skills: drawio, gateway companion, reverse-engineering-anything.
- **Local testing (2026-12-15)**: functional smoke (`claude -p`
  end-to-end), payload measurements (SpendLogs), MCP isolation,
  `claude doctor`, the anchor-fix verification.
- **Research (2026-12-15)**: the official changelog/docs (2.1.330 →
  2.1.347), env-vars + settings-reference + model-config +
  llm-gateway-protocol, LiteLLM docs (native_passthrough,
  claude_code_compatibility), the model-deprecations page.

## 1. What the research and testing established

1. **End-to-end works**: `claude -p` → `/v1/messages`
   (`anthropic_messages`) → LiteLLM bridge → MaaS → `"ok"` (4.8 s).
   `claude doctor` clean; gateway mode correctly recognized
   (managed settings, org policy, Remote Control degrade as
   first-party-only).
2. **Payload economics (measured)**: base **~19.8k prompt tokens**;
   **+3.2k with drawio + rea MCP** — REA's 263 tools cost ~3k here vs
   ~195k in codex (Claude Code presents MCP tools compactly). The
   lean-bundle question does not apply; registrations stay.
3. **Version**: latest is **2.1.347** (2026-12-14); we are 17 patch
   releases behind. The 2.1.345–2.1.347 fixes explicitly target our
   stack: gateway-resume losing thinking + prompt cache (2.1.346),
   LiteLLM fallback model failures (2.1.347), effort rewritten by
   gateways (2.1.347), unexplained-400 recovery (2.1.347), plus
   2.1.334's thinking-off retry fix. No breaking change hits our
   path (CLAUDE_CONFIG_DIR/TLS/xargs rules don't apply).
4. **Settings surface**: `ANTHROPIC_SMALL_FAST_MODEL` is **deprecated**
   (→ `ANTHROPIC_DEFAULT_HAIKU_MODEL`, which we already also set);
   `ANTHROPIC_DEFAULT_OPUS/SONNET/HAIKU_MODEL`,
   `CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY`,
   `CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL` all current;
   `modelOverrides` + `modelPicker.behavesAs` are current and are the
   **only capability/window anchors that work behind
   ANTHROPIC_BASE_URL** (the `*_SUPPORTED_CAPABILITIES` vars have no
   effect behind a gateway). The `[1m]` suffix is the 1M-window
   selector — **correct here**: both our models really have 1M
   context (the catalog declares 1000000; the research's "wrong
   window" concern does not apply to this stack).
5. **The retired-anchor finding**: `claude-sonnet-4-5[1m]` (our glm
   anchor) is a **retired model ID** (Sonnet 4.5 retired 2026-11-30)
   — Claude Code warns on every run. **Fix verified empirically**:
   `claude-sonnet-5-5[1m]` (the current generation) runs clean, no
   warning. Haiku 4.5 (deepseek's anchor) is still active — no
   change needed.

### 1a. The integration-architecture review (user question, 2026-12-16)

*"What is the best way to plug MaaS into Claude Code — bare names,
`claude-` prefix, `anthropic-` prefix; does Claude Code need
mappings or accept external models?"* Answered by extensive research
(Anthropic's llm-gateway-connect/protocol/model-config docs,
LiteLLM's claude_non_anthropic_models tutorial + client_setup), the
**official Huawei MaaS Anthropic-compatible API documentation**
(support.huaweicloud.com, model-call-022), plus local empirics:

1. **MaaS speaks Anthropic Messages natively — officially
   documented**: the endpoint
   `https://api-ap-southeast-1.modelarts-maas.com/anthropic/v1/messages`
   is the documented Anthropic-compatible API, supporting exactly our
   two models (`glm-5.3`, `deepseek-v4.1-flash-1017`), with **both
   auth headers official** (`x-api-key` and `Authorization: Bearer`).
   **Constraint: CN-Hong Kong only** — our region (ap-southeast-1) ✓;
   a future region change would lose this endpoint. Our claude-*
   deployments point at it directly — a true Anthropic-protocol path,
   **not** the lossy translation. Verified by probe: `thinking` is
   accepted and the response carries a **signed thinking block**
   (`content.signature` — officially documented: "Complete encrypted
   thinking content"), so cross-turn thinking replay is the designed
   behavior.
2. **The naming verdicts**:
   - **Bare names work** (verified: `glm-5.3` via `/v1/messages`
     auto-translates and answers) but: the `/model` picker ignores
     them (discovery keeps only IDs containing `claude` or
     `anthropic`), every request fires the
     `[claude-code:unrecognized_model]` diagnostic + the
     unrecognized-model warning, the full modern Claude request
     shape is sent (adaptive thinking etc. → 400-risk absorbed by
     auto-retry), and a bare name shared between OpenAI and
     Anthropic deployments is LiteLLM's documented random-routing
     anti-pattern.
   - **`anthropic-` prefix**: no advantage — same discovery pass,
     same unrecognized status for capabilities, and more confusing
     (reads as the vendor for a Huawei model).
   - **`claude-` prefix (current)**: deterministic routing to the
     dedicated Anthropic-protocol deployments + picker visibility.
     The prefix alone does not change wire behavior (capability
     recognition matches known Anthropic IDs, not prefixes) — that
     is what the modelOverrides/behavesAs anchors provide.
   - **Verdict: keep `claude-*`.**
3. **Mapping requirements**: Claude Code accepts any model string
   (it "can't tell which upstream you forward to" — documented), so
   external models work without mapping; **but** the
   `opus`/`sonnet`/`haiku` aliases MUST be pinned
   (`ANTHROPIC_DEFAULT_*_MODEL`) or subagents and background tasks
   resolve to built-in Anthropic IDs and fail on the gateway — our
   env vars are required, not optional. `modelOverrides` is
   Anthropic's documented mechanism for gateway aliases: correct
   capability gating + silencing the unrecognized-model diagnostic.
4. **The auth finding (must-fix)**: Anthropic's gateway docs
   prescribe **`ANTHROPIC_AUTH_TOKEN`** (Bearer) over
   `ANTHROPIC_API_KEY` (x-api-key) — LiteLLM's client-setup doc
   names AUTH_TOKEN, and API_KEY carries interactive
   approval-prompt semantics. We currently set ANTHROPIC_API_KEY →
   switch proposed.
5. **The cost trade-off (measured + officially confirmed)**: the
   native anthropic endpoint **accepts `cache_control` but delivers
   no cache discounts** — two identical 2,021-token requests both
   billed at full input price ($0.00284 = 2021 × 1.4e-06 exactly;
   zero cache_creation/cache_read), while the OpenAI side of the
   same model bills ~86–90% of warm prefixes at the cache-read rate
   (the bare-name translation request rode it: ~12.8k of 14.8k
   tokens discounted). **The official docs confirm this is by
   design, not a gap**: `cache_control` is not a documented request
   parameter (the `system` param is string-form only), and the
   documented usage fields carry cache counters that return 0.
   Practical impact: the claude path pays
   **~10× the per-request prefix cost** vs opencode/codex for the
   same model (~$0.028 vs ~$0.003 per warm request at the ~20k
   prefix) — the price of native protocol + signed thinking.
   Documented as a TOOLS.md limitation; acceptable for a secondary
   tool, worth knowing for heavy use.
6. **`reasoning_effort` is officially documented on this endpoint —
   for BOTH models, with different semantics than the OpenAI
   side**: glm `low` = lightweight / `high` = enhanced / `max` =
   deep (**default max**); deepseek `none` = thinking off / `low` /
   `high`-`max` (**default high**). (The OpenAI endpoint's glm
   mapping is two-level: low = enhanced, high = deep — the codex
   catalog is correct for that side.) **Empirically** (probe, same
   train prompt × 2 runs per level): no measurable differentiation
   for glm — low/high/max all thought ~370–480 chars, all correct —
   the parameter is accepted but glm's thinking depth appears fixed
   (paralleling the deepseek-on-OpenAI finding). Claude Code's
   effort controls are therefore effectively cosmetic for glm on
   this path; recorded, not actionable.

### 1b. Gateway compat (the 3a carry-overs — corrected by the architecture review)

- **Thinking**: the earlier "mapped to reasoning, dropped on replay"
  analysis applies to the **translation path only**. Our claude-*
  path is native protocol: signed thinking blocks are returned.
  Cross-turn signature replay validation is untested; Claude
  Code's documented auto-retry strips rejected signatures, and
  `CLAUDE_CODE_DISABLE_REPLAYED_THINKING_PROBE=1` is the escape
  hatch if signature-400s recur. Nothing to configure.
- **Prompt caching**: `cache_control` is accepted natively (not
  dropped by translation) but MaaS's anthropic endpoint delivers
  no cache discounts (§1a.5) — full input price per request. Do not
  use `LITELLM_ENABLE_ANTHROPIC_PROMPT_CACHING` (Anthropic/Bedrock
  first-party only). Leave the attribution block default.
- **`compatibility.cacheFormat`**: **not applicable** — an
  opencode-only concept; Claude Code has no analogue.
7. **Subagents work through the gateway** (client-side; the
   Explore/Agent tool resolves via the `opus`/`sonnet`/`haiku` aliases
   → our `ANTHROPIC_DEFAULT_*_MODEL` mappings). Optional
   `CLAUDE_CODE_GATEWAY_HINT_HEADERS=1` adds cost-attribution headers
   (default-first: leave off).
8. **Web search: OFF** — server-side only (Anthropic's backend), off
   behind gateways; not configurable. `WebFetch` works for known URLs.
   The documented alternative is a search MCP server.
9. **Modality: no declaration exists** — Claude Code has no
   per-model image-capability flag (unlike opencode `modalities` /
   codex `input_modalities`). Pasting an image into a glm session
   inlines it → the upstream 400, and a known bug makes the refused
   image poison later turns (#107464; #62009 crashes via custom
   endpoints) until `/rewind` or `/clear`. Practical posture: image
   work goes to `claude-deepseek-v4.1-flash-1017` (vision).
10. **Auto-updater**: on by default (channel `latest`) — it already
    moved 2.1.326 → 2.1.330 silently. Control levers:
    `DISABLE_AUTOUPDATER=1` (manual `claude update` still works) or
    the stricter `DISABLE_UPDATES=1` (blocks manual too — for
    owned-distribution only).

## 2. Items for decision

### 3c-1 [PROPOSE] Upgrade 2.1.330 → 2.1.347 + auto-updater posture

The 2.1.345–2.1.347 fixes target this exact stack (gateway resume
thinking/cache, LiteLLM fallback, effort, 400-recovery). Sub-decision:
(a) keep the vendor-default auto-updater (floats silently — it already
surprised us once), or (b) `DISABLE_AUTOUPDATER=1` and update
deliberately via `update.sh` (consistent with the stack's update model;
manual `claude update` still works).

### 3c-2 [PROPOSE — refined] The settings cleanup bundle

- Anchor fix (verified): `claude-sonnet-4-5[1m]` →
  `claude-sonnet-5-5[1m]` (glm's modelOverrides key + picker
  `behavesAs`) — kills the retired-model warning; `[1m]` kept (true 1M
  windows).
- Remove the deprecated `ANTHROPIC_SMALL_FAST_MODEL` (the current
  `ANTHROPIC_DEFAULT_HAIKU_MODEL` is already set).
- **Switch `ANTHROPIC_API_KEY` → `ANTHROPIC_AUTH_TOKEN`** (Bearer —
  Anthropic's prescribed gateway credential; avoids the API_KEY
  interactive approval-prompt semantics; LiteLLM's client-setup doc
  names AUTH_TOKEN).
- Touches: `03c_claude_code.sh` (the settings block), 03c re-run.

### 3c-7 [KEEP — recorded] The integration architecture

The extensive review (§1a) confirms the current design **is** the
documented best practice for this stack: `claude-*` names (deterministic
LiteLLM routing + picker visibility), native Anthropic-protocol
deployments (MaaS's `/anthropic` endpoint — signed thinking verified),
modelOverrides/behavesAs anchors (the documented capability mechanism),
and the alias env vars (required for subagents/background tasks). Bare
names and the `anthropic-` prefix are ranked below (§1a.2). The one
trade-off — no cache discounts on the anthropic path (~10× the
per-request prefix cost vs the OpenAI side, §1a.5) — is documented as
a TOOLS.md limitation rather than changed: the alternative (bare names
on the translation path) costs picker visibility, diagnostics noise,
and the routing anti-pattern.

### 3c-3 [KEEP] MCP registrations (drawio + rea)

Measured cheap (~3.2k tokens/request) — unlike codex's ~195k.

### 3c-4 [KEEP — documented, nothing to configure] Gateway compat

No cross-turn thinking continuity; automatic best-effort caching;
cacheFormat N/A. All documented as expected behavior (TOOLS.md +
REFERENCE).

### 3c-5 [KEEP] The assessed features

Subagents (work via the alias mappings), gateway model discovery,
WebFetch; web search off (server-side-only — a search MCP is the
documented path if ever needed); no modality declaration exists
(practical posture documented).

### 3c-6 [PROPOSE] Fill the TOOLS.md Claude Code section

Fold-in recorded in plan.md; populated from the above.

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 3c-1 | `claude update` (or npm pin) → 2.1.347; auto-updater env per decision; 03c re-run |
| 3c-2 | `03c_claude_code.sh` settings block (anchor + env cleanup), 03c re-run |
| 3c-6 | TOOLS.md claude section; REFERENCE claude section sync |

Validation: 03c re-run (idempotent); `claude -p` smoke (no
retired-model warning; end-to-end ok); `claude doctor` clean;
`./scripts/05_validate.sh` full pass; SpendLogs spot-check.

## 4. Questions for this gate

1. **3c-1** (approved): upgrade to 2.1.347 + `DISABLE_AUTOUPDATER=1`.
2. **3c-2** (refined — re-confirm): the settings bundle now also
   switches `ANTHROPIC_API_KEY` → `ANTHROPIC_AUTH_TOKEN` alongside
   the anchor fix and the deprecated-env removal.
3. **3c-6 + 3c-7** (approved/record): fill the TOOLS.md section and
   record the architecture verdict (keep `claude-*`; the cost
   trade-off documented).
