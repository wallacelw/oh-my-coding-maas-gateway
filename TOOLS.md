# Coding Tools — Capabilities & Limitations

A comparison of every coding tool available in this stack: what each one
can do, and — just as important — what it cannot do in this deployment.
All tools route through the LiteLLM gateway to Huawei MaaS, so several
limits are shared.

**Status**: the opencode and Codex sections are verified (stage-3 reviews
3a/3b, 2026-12-15). The Claude Code and Pi sections are placeholders that
fill in as their stage reviews (3c/3d) complete.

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

| Capability | opencode + slim | opencode standalone | Codex CLI |
|---|---|---|---|
| Connection | Chat Completions via LiteLLM | Chat Completions via LiteLLM | Responses API, bridged by LiteLLM |
| Reasoning control | per-agent variants (`high`/`low`) | none (model default) | `model_reasoning_effort` (glm `high`/`low`; deepseek none) |
| Agents | 8 (orchestrator, oracle, council, librarian, explorer, designer, fixer, observer) | opencode built-ins only | none (subagents disabled) |
| Subagents | yes — native + advisory chains (depth 2 → @observer) | yes — native task tool | **no** |
| Council / consensus | yes — 3 councillors (alpha/beta/gamma) | no | no |
| Web search | **yes** — tinyfish (zero-key) | **yes** — tinyfish | **no** (needs an OpenAI backend) |
| Image input, deepseek sessions | inline (vision works) | inline (vision works) | inline (vision works) |
| Image input, glm sessions | saved to disk + delegated to @observer | **400** (no interception without the plugin) | path-referenced (never inlined; shell analysis possible) |
| MCP servers registered | drawio + rea | drawio + rea | none (lean — add via `04_skills_mcps.sh`) |
| Skills installed | drawio, gateway companion, reverse-engineering-anything | (same config; skill loading is opencode core) | none from this repo (lean; codex bundled skills remain, default) |
| Compaction | summary-based (native N/A via LiteLLM) | summary-based | local (remote compaction unsupported for MaaS) |
| Background / task tools | `task_status` / `task_cancel` / `task_reply` / `task_report` (slim, native mode) | opencode native background | unified exec, background terminals |
| Sandbox | permissions config | permissions config | bubblewrap (`read-only` / `workspace-write` / `danger-full-access`) + approval policies |
| Update behavior | notify (never auto-installs); slim toast (never installs) | notify | npm install + startup check |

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

## Claude Code CLI *(placeholder — stage 3c review pending)*

Current known state (to be verified and expanded in the 3c review):

- `claude` 2.1.330 (vendor auto-updater floats the version; no pin).
- Connects via the Anthropic Messages API (`/v1/messages`) through
  LiteLLM; models `claude-glm-5.3` (default) and
  `claude-deepseek-v4.1-flash-1017` (fast/haiku), recognized via
  `modelOverrides` + `modelPicker` `[1m]` anchors.
- drawio + rea MCP registered in `~/.claude.json` (`.mcpServers`);
  skills: drawio, gateway companion, reverse-engineering-anything.
- Open questions for 3c: thinking-signature handling through the
  gateway, prompt-cache behavior on the Anthropic endpoint,
  `compatibility.cacheFormat` relevance, subagent support, web search
  availability, the same lean-bundle and modality questions answered
  for Codex in 3b.

## Pi Agent *(placeholder — stage 3d review pending)*

Current known state (to be verified and expanded in the 3d review):

- pi 1.4.0 installed (upstream 1.6.0 — bump decision pending).
- Connects through LiteLLM (`~/.pi/agent/models.json`);
  drawio + rea MCP registered (`~/.pi/agent/mcp.json`).
- Open questions for 3d: version bump, models.json/compat knobs,
  subagent/websearch/compaction capabilities, the same modality
  questions answered for Codex in 3b.
