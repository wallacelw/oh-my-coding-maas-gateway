# Stage 3c — Claude Code (dossier)

Status: **FOR REVIEW — research in flight**
Built: 2026-12-15 · branch `opencode-v2` @ `77e56d2` (VERSION 2.3.0)
User order: opencode → codex → **claude** → pi.

## Evidence base

- **Live**: claude **2.1.330** (npm-global; the vendor auto-updater moved
  it 2.1.326 → 2.1.330 on 2026-11-23 — auto-updates enabled, channel
  `latest`; 03c installs npm latest, no pin); `~/.claude/settings.json`
  (env block: ANTHROPIC_BASE_URL/KEY, ANTHROPIC_MODEL,
  ANTHROPIC_SMALL_FAST_MODEL, ANTHROPIC_DEFAULT_OPUS/SONNET/HAIKU_MODEL,
  CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY,
  CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL; `modelOverrides` with `[1m]`
  anchors; `modelPicker` options with `behavesAs`); `~/.claude.json`
  (`autoInstallIdeExtension: false`, `.mcpServers`: drawio + rea);
  skills: drawio, gateway companion, reverse-engineering-anything.
- **Local testing (2026-12-15)**: functional smoke (`claude -p`
  end-to-end), payload measurements (SpendLogs), MCP isolation,
  `claude doctor`.
- **Research (in flight)**: latest version + changelog, settings
  surface, thinking-signature + cache_control bridge compat,
  subagents, web search, auto-updater posture, modality handling.

## 1. What the local testing established

1. **End-to-end works**: `claude -p` → `/v1/messages`
   (`anthropic_messages` call type) → LiteLLM bridge → MaaS → `"ok"`
   (4.8 s).
2. **Payload economics (measured)**: base **~19.8k prompt tokens**
   (Claude Code system + tools); **+3.2k with drawio + rea MCP** —
   REA's 263 tools cost ~3k here vs **~195k in codex** (Claude Code
   presents MCP tools compactly). The lean-bundle question that
   applied to codex does **not** apply here — the registrations are
   cheap and can stay.
3. **The retired-model warning**: the `claude-sonnet-4-5[1m]` anchor
   makes Claude Code warn *"Claude Sonnet 4.5 was retired on November
   30, 2026"* on every run — cosmetic, but the anchor choice needs
   updating to a current Anthropic ID (research: which).
4. **Cold-start cost**: ~23k prompt tokens ≈ **$0.03** per fresh
   session; warm-run cache behavior through the bridge is a research
   item (§2, 3c-4).
5. **`claude doctor` clean**: no installation issues; gateway mode
   correctly recognized — managed settings, organization policy, and
   Remote Control degrade cleanly as first-party-only
   ("not available with a custom ANTHROPIC_BASE_URL"); auto-updates
   enabled (channel latest); feature-flag evaluation disabled by
   DISABLE_TELEMETRY.

## 2. Items for decision (pending research)

- **3c-1 [PROPOSE]** Version posture: 2.1.330 vs latest; the
  auto-updater default (enabled) for a gateway deployment.
- **3c-2 [PROPOSE]** Fix the retired-model anchor warning
  (`claude-sonnet-4-5[1m]` → a current ID).
- **3c-3 [KEEP]** MCP registrations (drawio + rea) — measured cheap
  (~3.2k tokens), unlike codex.
- **3c-4 [QUESTION]** Gateway compat: thinking blocks + signatures
  through the bridge; cache_control translation and warm-run cache
  behavior on the Anthropic endpoint; compatibility.cacheFormat
  relevance.
- **3c-5 [QUESTION]** Subagents, web search, and image/modality
  handling (text-only claude-glm-5.3 + pasted images).
- **3c-6 [PROPOSE]** Fill the TOOLS.md Claude Code section (fold-in
  recorded in plan.md).

## 3. Questions for this gate

Pending the research lane — will be finalized with the dossier
revision.

## 4. Open questions carried from 3a

- `compatibility.cacheFormat: "anthropic"` — the opencode docs call it
  out for Claude models via OpenAI proxies; relevance to Claude Code
  via an Anthropic-compatible proxy (research item 3c-4).
- Thinking-signature handling for non-Anthropic backends (research
  item 3c-4).
