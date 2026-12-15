# Coding Tools — Capabilities & Limitations

A comparison of every coding tool available in this stack: what each one
can do, and — just as important — what it cannot do in this deployment.
All tools route through the LiteLLM gateway to Huawei MaaS, so several
limits are shared.

**Status**: the opencode, Codex, and Claude Code sections are verified
(stage-3 reviews 3a/3b/3c, 2026-12-15/16). The Pi section is a
placeholder that fills in as its stage review (3d) completes.

## Shared backbone (applies to every tool)

- **Connection**: LiteLLM proxy (`127.0.0.1:4000`) → Huawei MaaS, single
  account key, 2 deployments per model (full pool + documented sharing).
- **Models**: `glm-5.3` (flagship reasoning, text-only, always thinks —
  `low` = enhanced thinking, `high` = deep) and
  `deepseek-v4.1-flash-1017` (fast, vision-capable, thinking at the
  provider default — `reasoning_effort` is ignored by MaaS for it,
  verified empirically).
- **No first-party cloud features anywhere**: server-side web search,
  remote/provider compaction, and hosted tool backends are OpenAI /
  Anthropic first-party services — unavailable through the gateway.
- **MaaS tool-type restriction**: only `type: "function"` tools are
  accepted; `type: "namespace"` tools are rejected (this is why Codex
  subagents are disabled).
- **Prompt-cache economics**: the provider prompt-cache serves ~90% of
  input tokens at ~10% of input price on warm traffic; identical
  prefixes across requests are cheap, cold starts pay full input price.

## At a glance

| Capability | opencode + slim | opencode standalone | Codex CLI | Claude Code |
|---|---|---|---|---|
| Connection | Chat Completions via LiteLLM | Chat Completions via LiteLLM | Responses API, bridged by LiteLLM | `/v1/messages` — native passthrough (Anthropic body unchanged) |
| Reasoning control | per-agent variants (`high`/`low`) | none (model default) | `model_reasoning_effort` (glm `high`/`low`; deepseek none) | picker/effort (cosmetic for glm on this endpoint) |
| Agents | 8 (orchestrator, oracle, council, librarian, explorer, designer, fixer, observer) | opencode built-ins only | none (subagents disabled) | subagents (client-side Explore/Agent tool) |
| Subagents | yes — native + advisory chains (depth 2 → @observer) | yes — native task tool | **no** | yes — via the alias mappings |
| Council / consensus | yes — 3 councillors (alpha/beta/gamma) | no | no | no |
| Web search | **yes** — tinyfish (zero-key) | **yes** — tinyfish | **no** (needs an OpenAI backend) | **no** (Anthropic server-side only) |
| Image input, deepseek sessions | inline (vision works) | inline (vision works) | inline (vision works) | inline (vision works) |
| Image input, glm sessions | saved to disk + delegated to @observer | **400** (no interception without the plugin) | path-referenced (never inlined; shell analysis possible) | **400 + poisons the session** (no client-side gating — use deepseek for images) |
| Prompt caching | provider cache, automatic (~90% warm reads) | provider cache, automatic | provider cache, automatic | **explicit, system-block breakpoints — works through the passthrough** (~5× cheaper warm requests) |
| MCP servers registered | drawio + rea | drawio + rea | none (lean — add via `04_skills_mcps.sh`) | drawio + rea (~3.2k tokens — compact) |
| Skills installed | drawio, gateway companion, reverse-engineering-anything | (same config; skill loading is opencode core) | none from this repo (lean; codex bundled skills remain, default) | drawio, gateway companion, reverse-engineering-anything |
| Compaction | summary-based (native N/A via LiteLLM) | summary-based | local (remote compaction unsupported for MaaS) | Claude Code auto-compact (`context_management` beta) |
| Background / task tools | `task_status` / `task_cancel` / `task_reply` / `task_report` (slim, native mode) | opencode native background | unified exec, background terminals | background tasks (haiku alias) |
| Sandbox | permissions config | permissions config | bubblewrap (`read-only` / `workspace-write` / `danger-full-access`) + approval policies | permission prompts + bash controls |
| Update behavior | notify (never auto-installs); slim toast (never installs) | notify | npm install + startup check | `DISABLE_AUTOUPDATER=1` — deliberate updates only |

## opencode + slim plugin (the primary tool)

`opencode` 2.5.1 with `oh-my-opencode-slim` 3.0.9 — the full setup.

### Capabilities

- **8 agents** with per-agent model + reasoning-variant assignments
  (orchestrator/oracle on glm `high`; librarian/explorer/designer/observer
  on deepseek `low`; fixer/council on deepseek `high`).
- **Council Mode**: 3 councillors run in parallel (alpha/beta on glm,
  gamma on deepseek) with focus directives; synthesis carries the
  standard three-section report.
- **2 presets**: LiteLLM-Default (proxy) and Huawei-MaaS-Default
  (direct), switchable per session.
- **Observer + image routing** (`auto`): pasted images in glm sessions
  are saved to `.opencode/images/<session>/` and delegated to @observer
  (deepseek) instead of 400ing.
- **Advisory subagent chains** (`experimental.subagent_depth: 2`):
  explorer/oracle/designer/councillors can reach @observer.
- **Task tools** (native background mode): exact-ID `task_status`,
  `task_cancel`, `task_reply`, `task_report`.
- **MCP**: drawio + rea registered; reached via Code Mode (`execute`).
- **Web search**: tinyfish, zero-key.
- Skills: drawio, gateway companion, reverse-engineering-anything.

### Limitations

- **Image routing covers pasted inline-byte images only** (PNG/JPEG/
  GIF/WebP): uri-referenced files, PDFs, and tool-produced media stay
  inline — a PDF pasted into a glm session still 400s.
- **No client-side fallback** (deliberate): the plugin's fallback was
  sticky and landed on equally rate-limited models; agents always run
  their configured model.
- **Native compaction unavailable** (provider-dependent, OpenAI
  Responses-only): summary compaction only.
- **Warming off** (default, deliberate): active traffic keeps the cache
  warm; warming would fire up to 7 transient requests per idle 30-min
  window.
- **Council custom synthesis prompts** lose the standard report format
  on 3.0.9 (#1974) — not applicable here (seat prompts only); the
  restore block is documented in the 3a dossier §7.
- **Rare init wedge** (#1991, upstream, open): plugin loads but v2 init
  never runs — no slim log, prompts hang. No reliable recovery; playbook
  in the 3a dossier §7.
- **Plugin-API skew** (host `@opencode-ai/plugin@1.17.13` vs slim's
  1.18.32): byte-identical shim, no risk; future-bump checklist in the
  3a dossier §7.

## opencode standalone

The same `opencode` binary without the slim plugin (e.g., if the plugin
is uninstalled).

### Capabilities

- Everything opencode v2 core provides: native subagents (task tool),
  shell, built-in language servers (`lsp: true`), Code Mode (`execute`),
  automations, worktrees, snapshots, web search (tinyfish — config-level,
  not plugin-level), skills, MCP servers, summary compaction.
- The gateway config (models, limits, glm text-only modalities
  declaration) is opencode-level and applies unchanged.

### Limitations

- **No slim agents, council, presets, or observer** — the 8-agent role
  structure, Council Mode, and per-agent model/variant control are all
  plugin features.
- **Pasted images in glm sessions still 400**: the save-and-delegate
  interception is plugin code (`image_routing`); standalone opencode
  attaches the image and the upstream rejects it. (The glm text-only
  `modalities` declaration makes the capability report honest, but only
  the plugin acts on it.)
- No task tools (`task_status`/`task_cancel`/`task_reply`/
  `task_report`), no advisory→observer chains.

## Codex CLI

`codex-cli` 0.177.4 (npm latest; lean install — no bundles).

### Capabilities

- **Agentic coding** with unified exec (resumable commands), apply
  patch, plan review (`codex review`), session resume/fork/queue,
  non-interactive `codex exec`.
- **Reasoning effort control**: `model_reasoning_effort = "high"` in
  `config.toml` (persistent) or the `/model` picker — glm offers
  `high`/`low`, verified to reach MaaS and differentiate thinking depth;
  per-session override without config via the picker.
- **Honest image handling** (catalog `input_modalities`): glm is
  text-only — pasted images are referenced by path (never inlined, no
  400 possible), `view_image` is gated, and the model can still analyze
  image files via shell (verified: it decoded a PNG pixel with python);
  deepseek sessions inline images and vision works.
- **Sandboxing**: bubblewrap (`read-only` / `workspace-write` /
  `danger-full-access`) with approval policies — the strictest sandbox
  story of the three.
- Local summary compaction (auto at ~90% of the context window).
- MCP support (per-tool optional — none registered in the lean install;
  add via `04_skills_mcps.sh`).
- Codex's own bundled skills remain (default on).

### Limitations

- **No web search** — Codex's web search is an OpenAI first-party
  backend service; unavailable through the LiteLLM gateway.
- **No subagents / multi-agent** — disabled (`[agents] enabled =
  false`): multi-agent mode sends `type: "namespace"` tools that MaaS
  rejects. No council, no parallel agent roles.
- **deepseek reasoning effort is ignored by the provider** (verified):
  its thinking always runs at the MaaS default regardless of the effort
  sent.
- **No remote compaction** (OpenAI Responses first-party): local
  summaries only.
- **image_generation is default-on but unsupported here**: if invoked
  it fails cleanly against MaaS (no OpenAI images endpoint behind the
  gateway).
- Memories off (default).
- MCP payload economics: registering REA would add ~195k tokens to
  every request (measured) — which is why the install is lean.

## Claude Code CLI

`claude` 2.1.347 (updates pinned: `DISABLE_AUTOUPDATER=1` — deliberate
updates via `update.sh` / `claude update`).

### Capabilities

- **Agentic coding with subagents** — the client-side Explore/Agent
  tool works through the gateway (the `opus`/`sonnet`/`haiku` aliases
  are pinned to gateway models via `ANTHROPIC_DEFAULT_*_MODEL` —
  required; unmapped aliases break subagents and background tasks on
  a gateway).
- **Native Anthropic protocol end-to-end**: the claude-* deployments
  use LiteLLM's native `/v1/messages` passthrough (`custom_openai/` +
  `supported_endpoints` opt-in) — the request body reaches MaaS's
  officially documented Anthropic-compatible endpoint unchanged.
- **Prompt caching works** (verified end-to-end): Claude Code's
  system-block `cache_control` breakpoints survive the gateway, MaaS
  honors them (explicit caching, ≥ ~2,048-token prefixes), and warm
  requests bill at the cache-read price — **~5× cheaper** than full
  input on the ~23k-token prefix.
- **Signed thinking blocks** (officially documented on MaaS's
  anthropic endpoint; `thinking` with budget accepted).
- MCP: drawio + rea — measured **~3.2k tokens/request** (compact
  presentation; vs ~195k for the same REA in codex).
- Skills: drawio, gateway companion, reverse-engineering-anything.
- Model picker via gateway discovery (`claude-*` IDs) +
  `modelOverrides` anchors (`claude-sonnet-5-5[1m]` → glm,
  `claude-haiku-4-5[1m]` → deepseek) — the only capability anchors
  that work behind `ANTHROPIC_BASE_URL`.

### Limitations

- **No web search** — Anthropic server-side only, off behind gateways;
  `WebFetch` works for known URLs; a search MCP server is the
  documented path if ever needed.
- **Auto mode is disabled** (a side effect of the model allowlist) —
  the permission-classifier convenience is unavailable; manual
  permission prompts work normally.
- **No per-model image declaration** (unlike opencode `modalities` /
  codex `input_modalities`): pasting an image into a glm session
  inlines it → the upstream 400, and the refused image **poisons
  later turns** (known bug) until `/rewind` or `/clear`. Image work
  goes to `claude-deepseek-v4.1-flash-1017` (vision).
- **`reasoning_effort` is cosmetic for glm** on this endpoint —
  officially documented levels (low/high/max, default max) but
  empirically no thinking-depth differentiation (probe-verified);
  deepseek defaults to high.
- Cross-turn thinking-signature replay is untested; Claude Code's
  documented auto-retry strips rejected signatures if the upstream
  refuses them.
- The anthropic endpoint's `cache_creation_input_tokens` never
  reports writes — judge caching by `cache_read_input_tokens`.

## Pi Agent *(placeholder — stage 3d review pending)*

Current known state (to be verified and expanded in the 3d review):

- pi 1.4.0 installed (upstream 1.6.0 — bump decision pending).
- Connects through LiteLLM (`~/.pi/agent/models.json`);
  drawio + rea MCP registered (`~/.pi/agent/mcp.json`).
- Open questions for 3d: version bump, models.json/compat knobs,
  subagent/websearch/compaction capabilities, the same modality
  questions answered for Codex in 3b.
