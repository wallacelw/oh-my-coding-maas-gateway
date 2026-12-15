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
6. **Gateway compat (the 3a carry-overs, closed)**:
   - **Thinking**: LiteLLM maps Anthropic `thinking` to the
     provider's reasoning parameter inbound; signed thinking blocks
     have no Chat-Completions equivalent and are dropped on replay —
     **no cross-turn thinking continuity** (the model reasons fresh
     each turn). Claude Code auto-strips rejected signatures and
     retries; escape hatch `CLAUDE_CODE_DISABLE_REPLAYED_THINKING_PROBE=1`
     only if signature-400s recur. Nothing to configure.
   - **Prompt caching**: `cache_control` blocks are **dropped** on
     the Chat-Completions translation; caching is whatever huawei_maas
     does automatically (best-effort). Do not use
     `LITELLM_ENABLE_ANTHROPIC_PROMPT_CACHING` (Anthropic/Bedrock
     only). Leave the attribution block default (stable since
     2.1.181).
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

### 3c-2 [PROPOSE] The settings cleanup bundle

- Anchor fix (verified): `claude-sonnet-4-5[1m]` →
  `claude-sonnet-5-5[1m]` (glm's modelOverrides key + picker
  `behavesAs`) — kills the retired-model warning; `[1m]` kept (true 1M
  windows).
- Remove the deprecated `ANTHROPIC_SMALL_FAST_MODEL` (the current
  `ANTHROPIC_DEFAULT_HAIKU_MODEL` is already set).
- Touches: `03c_claude_code.sh` (the settings block), 03c re-run.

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

1. **3c-1**: approve the 2.1.347 upgrade — and the auto-updater
   posture: (a) vendor default (floats) or (b) `DISABLE_AUTOUPDATER=1`
   + deliberate updates (recommended — matches the stack's update.sh
   model)?
2. **3c-2 + 3c-6**: apply the settings cleanup bundle (anchor fix +
   deprecated-env removal) and fill the TOOLS.md section?
