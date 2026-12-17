# Coding Tools — Capabilities & Limitations

A comparison of every coding tool available in this stack: what each one
can do, and — just as important — what it cannot do in this deployment.
All tools route through the LiteLLM gateway to Huawei MaaS, so several
limits are shared.

**Status**: all five tool sections are verified (stage-3 reviews
3a/3b/3c/3d, 2026-12-15/17). The comparison is complete.

## Shared backbone (applies to every tool)

- **Connection**: LiteLLM proxy (`127.0.0.1:4000`) → Huawei MaaS, single
  account key, 2 deployments per model (full pool + documented sharing).
- **Models**: `glm-5.3` (flagship reasoning, text-only, always
  thinks — accepts `reasoning_effort` **`low`/`high`/`max`**; the
  anthropic-endpoint docs map low = lightweight, high = enhanced,
  max = deep, default max) and `deepseek-v4.1-flash-1017` (fast,
  vision-capable; effort **ignored by MaaS on the OpenAI endpoint** —
  verified empirically — but officially supported on the anthropic
  endpoint: none/low/high/max — high or max = deep
  reasoning, default high).
- **No first-party cloud features anywhere**: server-side web search,
  remote/provider compaction, and hosted tool backends are OpenAI /
  Anthropic first-party services — unavailable through the gateway.
- **MaaS tool-type restriction**: only `type: "function"` tools are
  accepted; `type: "namespace"` tools are rejected (this is why Codex
  subagents are disabled).
- **Lean by default, bundles via 04**: no tool carries MCP
  servers or skills in its default state — `04_skills_mcps.sh` is
  the sole installer (and, per the stage-4 fold-in, the future
  uninstaller) for every bundle on every tool. One documented
  carve-out: slim's explorer agent keeps its plugin-default MCPs
  `[context7, gh_grep]` (plugin-internal docs/GitHub-search tools,
  not external registrations — user decision).
- **Updates locked to the stack**: no tool self-updates or checks
  for updates; every component updates only with the whole stack
  via `update.sh`.
- **Prompt-cache economics**: the provider prompt-cache serves ~90%
  of input tokens at a fraction of input price on warm traffic
  (cache-read vs input per token: glm ~19%, deepseek ~2%);
  identical prefixes across requests are cheap, cold starts pay
  full input price.

## At a glance

| Capability | opencode + slim | opencode standalone | Codex CLI | Claude Code | Pi |
|---|---|---|---|---|---|
| Connection | Chat Completions via LiteLLM | Chat Completions via LiteLLM | Responses API, bridged by LiteLLM | `/v1/messages` — native passthrough (Anthropic body unchanged) | Chat Completions via LiteLLM (`openai-completions`) |
| Reasoning control | per-agent variants (`high`/`low`) | none (model default) | `model_reasoning_effort` (glm `low`/`high`/`max`; deepseek none) | picker/effort (cosmetic for glm on this endpoint) | `/thinking` levels + `--model id:level` (glm `low`/`high`/`max`; default `high` — `medium` 400s on MaaS) |
| Agents | 8 (orchestrator, oracle, council, librarian, explorer, designer, fixer, observer) | opencode built-ins only | none (subagents disabled) | subagents (client-side Explore/Agent tool) | none (not built in — extensions exist) |
| Subagents | yes — native + advisory chains (depth 2 → @observer) | yes — native task tool | **no** | yes — via the alias mappings | **no** (third-party extensions only) |
| Council / consensus | yes — 3 councillors (alpha/beta/gamma) | no | no | no | no |
| Web search | **yes** — tinyfish (zero-key) | **yes** — tinyfish | **no** (needs an OpenAI backend) | **no** (Anthropic server-side only) | **no** (the `pi-web-access` extension + provider keys) |
| Image input, deepseek sessions | inline (vision works) | inline (vision works) | inline (vision works) | inline (vision works) | inline (vision works — declared `input`) |
| Image input, glm sessions | saved to disk + delegated to @observer | **400** (no interception without the plugin) | path-referenced (never inlined; shell analysis possible) | **400 + poisons the session** (no client-side gating — use deepseek for images) | **placeholder (no 400) + bash-tool analysis** — the best handling |
| Prompt caching | provider cache, automatic (~90% warm reads) | provider cache, automatic | provider cache, automatic | **explicit, system-block breakpoints — works through the passthrough** (~5× cheaper warm requests) | provider cache, automatic |
| MCP servers registered | none by default — add via `04_skills_mcps.sh` (reached via Code Mode; REA ≈ 195k tokens if registered) | none by default — add via 04 | none by default — add via 04 (REA ≈ 195k tokens — measured) | none by default — add via 04 (~3.2k tokens — compact presentation) | none by default — add via 04 (**codemode exposure — schemas not inlined, ~2.5k payload — the leanest**) |
| Skills installed | none by default — add via `04_skills_mcps.sh` | none by default — add via 04 | none by default — add via 04 (codex bundled skills remain, default) | none by default — add via 04 | none by default — add via 04 |
| Compaction | summary-based (native N/A via LiteLLM) | summary-based | local (remote compaction unsupported for MaaS) | Claude Code auto-compact (`context_management` beta) | built in, default on |
| Background / task tools | `task_status` / `task_cancel` / `task_reply` / `task_report` (slim, native mode) | opencode native background | unified exec, background terminals | background tasks (haiku alias) | codemode (built-in extension) |
| Sandbox | permissions config | permissions config | bubblewrap (`read-only` / `workspace-write` / `danger-full-access`) + approval policies | permission prompts + bash controls | permission gates (`tool_call`/`tool_result`) |
| Update behavior | **locked** — `update: "disable"`; slim `autoUpdate: false` | **locked** — `update: "disable"` | **locked** — `check_for_update_on_startup = false` | **locked** — `DISABLE_AUTOUPDATER=1` | **locked** — manual `pi update` only |
| All locked: updates only with the whole stack via `update.sh` |||||

## opencode + slim plugin (the primary tool)

`opencode` 2.5.1 with `oh-my-opencode-slim` 3.0.9 — the full setup.
Updates locked: `update: "disable"`, slim `autoUpdate: false`.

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
- **MCP + skills**: none by default — install via `04_skills_mcps.sh`
  (MCP reached via Code Mode (`execute`); REA ≈ 195k tokens if
  registered).
- **Web search**: tinyfish, zero-key.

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
  `low`/`high`/`max` (the official MaaS mapping: low = lightweight,
  high = enhanced, max = deep — default max). **`high` = enhanced —
  a deliberate, documented deviation from MaaS's `max` default**
  (deeper thinking spends more reasoning tokens); verified to reach
  MaaS and differentiate thinking depth; per-session override
  without config via the picker.
- **Honest image handling** (catalog `input_modalities`): glm is
  text-only — pasted images are referenced by path (never inlined, no
  400 possible), `view_image` is gated, and the model can still analyze
  image files via shell (verified: it decoded a PNG pixel with python);
  deepseek sessions inline images and vision works.
- **Sandboxing**: bubblewrap (`read-only` / `workspace-write` /
  `danger-full-access`) with approval policies — the strictest sandbox
  story of the five.
- Local summary compaction (auto at ~90% of the context window).
- MCP support (per-tool optional — none registered by default;
  add via `04_skills_mcps.sh`).
- Codex's own bundled skills remain (default on). Updates locked:
  `check_for_update_on_startup = false`.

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
- MCP + skills: none by default — install via `04_skills_mcps.sh`
  (measured **~3.2k tokens/request** when registered — compact
  presentation; vs ~195k for the same REA in codex).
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
  empirically no thinking-depth differentiation was measured
  (probe-verified), so the documented default does not imply
  deeper thinking in practice; deepseek defaults to high.
- Cross-turn thinking-signature replay is untested; Claude Code's
  documented auto-retry strips rejected signatures if the upstream
  refuses them.
- The anthropic endpoint's `cache_creation_input_tokens` never
  reports writes — judge caching by `cache_read_input_tokens`.

## Pi Agent

`pi` **1.10.0** (npm `@earendil-works/pi-coding-agent`) — the minimal,
extensible agent harness.

### Capabilities

- **Minimal agentic core**: read / bash / edit / write / grep / find /
  ls + the built-in `codemode` extension — small payloads, fast
  starts.
- **Thinking control**: `/thinking` levels (off..max) and the
  `--model id:level` suffix, enabled by the `reasoning: true`
  declaration. **glm accepts `low`/`high`/`max`** — pi's default
  `medium` 400s on MaaS, so the deployment default is `high`
  (= enhanced — a deliberate deviation from MaaS's `max`/deep
  default; deepseek ignores the effort field).
- **Image handling — the best of the five tools**: deepseek sessions
  get images inline (declared `input: ["text","image"]`); glm
  sessions get a **placeholder per request (no upstream 400**,
  TUI-only warning) — and the agentic model can still analyze the
  file via its bash tool (verified: glm decoded a PNG's dominant
  colors with PIL).
- **MCP via codemode exposure**: none registered by default —
  install via `04_skills_mcps.sh`; when registered, schemas are
  **not inlined** (the leanest payload of all five tools, ~2.5k
  tokens; tools reached through codemode scripts).
- Compaction built in (default on). Updates locked: manual
  `pi update` only.
- Per-model capability declarations (`input`, `reasoning`) are
  generated by `03d` from the gateway catalog's `VISION_MODELS` /
  `REASONING_MODELS` lists.

### Limitations

- **No subagents** — not built in (by design: pi "skips features like
  sub-agents"); third-party extensions exist if ever needed.
- **No web search** — not built in; the `pi-web-access` extension +
  provider keys would be required.
- **glm thinking levels restricted to `low`/`high`/`max`** (MaaS
  constraint — pi's `medium` default must stay overridden).
- No compat knobs set — the pi docs warn against enabling them
  speculatively; add one only on a concrete gateway error.
