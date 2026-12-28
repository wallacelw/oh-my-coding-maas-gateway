# Coding Tools — Capabilities & Limitations

What every coding tool in this stack can do — and what it cannot do in
this deployment. All tools route through the LiteLLM gateway to Huawei
MaaS, so several limits are shared.

**Status**: all five tool sections verified against the 2.5.0 stack
(stage-3 reviews 3a–3d + the stage-4 script reviews + the council doc
review, 2026-12-15/18), re-verified per component bump through the
project 2.6.11 (each section's review note carries its latest
re-verification). Every claim traces to a probe, a
measurement, or official documentation.

## Shared backbone (applies to every tool)

- **Connection**: LiteLLM proxy (`127.0.0.1:4000`) → Huawei MaaS —
  single account key, 2 deployments per model (full pool + documented
  sharing).
- **Models**: `glm-5.3` — flagship reasoning, text-only, always
  thinks; accepts `reasoning_effort` **`low`/`high`/`max`** (official
  mapping: low = lightweight, high = enhanced, max = deep; default
  max). `deepseek-v4.1-flash-1214` — fast, vision-capable; effort
  **ignored by MaaS on the OpenAI endpoint** (verified) but
  officially supported on the anthropic endpoint (none/low/high/max —
  high or max = deep; default high).
- **No first-party cloud features**: server-side web search,
  remote/provider compaction, and hosted tool backends are OpenAI /
  Anthropic first-party services — unavailable through the gateway.
- **MaaS tool-type restriction**: only `type: "function"` tools are
  accepted; `type: "namespace"` tools are rejected (why Codex
  subagents are disabled).
- **External bundles via 04 only**: no tool carries external MCP
  servers or additional skills in its default state —
  `04_skills_mcps.sh` is the sole installer for the additional
  bundles (the companion skill, REA, drawio; per-tool uninstall
  arrives with the stage-4 04 rework). A component's **own bundled
  defaults are part of that component and remain**: slim ships ~11
  skills and the explorer agent's plugin-default MCPs
  `[context7, gh_grep]`; Codex ships its own bundled skills.
- **Updates locked to the stack**: no tool self-updates or checks for
  updates; every component updates only to its homologated version
  (the repo's reviewed pin) via `update.sh`.
- **Prompt-cache economics**: the provider prompt-cache serves ~90% of
  input tokens at a fraction of input price on warm traffic
  (cache-read vs input per token: glm ~19%, deepseek ~2%); identical
  prefixes are cheap, cold starts pay full input price.

## At a glance

| Dimension | opencode + slim | opencode standalone | Codex | Claude Code | Pi |
|---|---|---|---|---|---|
| Connection | Chat Completions | Chat Completions | Responses API (bridged) | `/v1/messages` (native passthrough) | Chat Completions |
| Reasoning control | per-agent variants | none | `model_reasoning_effort` | picker/effort (cosmetic for glm) | `/thinking` + `:level` |
| Agents | **8 + council** | built-ins only | none | subagents | none |
| Subagents | **yes** (depth 2 → @observer) | yes | **no** | yes (via aliases) | **no** |
| Web search | **yes** (tinyfish) | **yes** | **no** | **no** | **no** |
| Images, deepseek sessions | inline | inline | inline | inline | inline |
| Images, glm sessions | saved + delegated to @observer | **400** | path-referenced + shell analysis | **400 + poisons the session** | **placeholder + bash analysis** |
| Prompt caching | automatic | automatic | automatic | **explicit — ~5× cheaper warm** | automatic |
| First-request payload | ~7k | — (unmeasured; no slim layer) | ~3k | ~23k | **~2.5k** |
| MCP & skills | plugin defaults (11 bundled skills + explorer MCPs); external via 04 | none (external via 04) | codex bundled skills (default); external via 04 | none (external via 04) | none (external via 04) |
| Compaction | summary | summary | local | auto-compact | built in |
| Background / task tools | slim task tools | native background | unified exec | background tasks (haiku alias) | codemode |
| Sandbox | permissions config | permissions config | bubblewrap + approvals | prompts + bash controls | permission gates |
| Updates | locked (`update: "disable"`) | locked (`update: "disable"`) | locked (`check_for_update_on_startup = false`) | locked (`DISABLE_AUTOUPDATER=1`) | locked (manual only) |

## opencode + slim — the primary tool

`opencode` 2.6.7 + `oh-my-opencode-slim` 3.0.10 — the full 8-agent setup.
*(2.6.5–2.6.7 reviewed live at the 2.6.8 bump: opencode now reads
reasoning-effort hints from LiteLLM's `/v1/model/info` — ours declare
none, so the per-agent variants still apply (verified: reasoning fires
through the gateway on a thinking prompt); the models.dev enrichment
adds opencode-catalog rows without touching our entries; slim 3.0.10
lifts its floor to opencode >= 2.6.0 (`OPENCODE_MIN_VERSION` synced)
and its council fixes verified live — three seats dispatched, joined
before the synthesis call, consensus delivered.)*

| Dimension | Detail |
|---|---|
| Connection | Chat Completions via LiteLLM; **2 presets** — LiteLLM-Default (proxy) / Huawei-MaaS-Default (direct), switchable per session |
| Reasoning control | Per-agent variants: orchestrator/oracle glm `high`; librarian/explorer/designer/observer deepseek `low`; fixer/council deepseek `high` |
| Agents & delegation | **8 agents** (orchestrator, oracle, council, librarian, explorer, designer, fixer, observer) + **Council Mode** — 3 councillors in parallel (alpha/beta glm, gamma deepseek) with focus directives and a three-section synthesis report; advisory chains (`subagent_depth: 2`) let explorer/oracle/designer/councillors reach @observer |
| Web search | **Yes** — tinyfish, zero-key |
| Image handling | deepseek: inline. glm: pasted images saved to `.opencode/images/<session>/` and delegated to @observer (deepseek) — no 400 |
| Parallel tool calls | **Default-on, every agent** (plugin agents included — fixer, explorer, council seats). **Verified live through the gateway** (2.7.0): three `sleep 3` commands in one assistant message started within 0.3s of each other and completed within 11ms — ~3s wall, not 9s serial; the slim `fixer` agent showed the same concurrency (batch 2+1, its pair completing within 1ms). glm-5.3 batches all calls into one message; deepseek-v4.1-flash-1214 often splits into 2+1 — model-chosen batching, concurrent execution either way. No config involved; a per-model `parallelToolCalls` native option exists if a model ever needs it disabled |
| Prompt caching | Provider cache, automatic; warming off (deliberate — active traffic keeps it warm). The TUI's live cache-hit display (default since opencode 2.6.0) is **verified accurate** (2.6.13): opencode's per-turn `cache.read` and cost match the LiteLLM spend rows exactly — `prompt_tokens` = opencode's input + cache.read, cost identical to 8 decimals (both apply MaaS's 18.6% cache-read price); the dashboard's ratio panel reads the same counters (cached / total input). Convention gap to know: opencode's "input" **excludes** cached tokens, LiteLLM's `prompt_tokens` and the dashboard **include** them. glm's automatic cache is best-effort — a warm turn can read less cache than the turn before it (observed 12,288 cold → 8,000 warm), and first turns routinely hit residual prefix cache |
| MCP & skills | **Plugin defaults** (present without 04): ~11 bundled skills — ai-estimates, clonedeps, codemap, deanchor, deepwork, oh-my-opencode-slim, reflect, simplify, step-back, verification-planning, worktrees (advertised via `autoinvoke_skills` unset = all) — plus the explorer agent's MCPs `[context7, gh_grep]`. **External bundles** (companion skill, REA, drawio): none by default — via 04; MCP reached via Code Mode (`execute`); REA ≈ 195k tokens if registered |
| Compaction | Summary-based (native N/A via LiteLLM) |
| Sandbox | Permissions config |
| Updates | Locked — `update: "disable"`; slim `autoUpdate: false` |
| Distinctive extras | Task tools (`task_status`/`task_cancel`/`task_reply`/`task_report`, native background mode) |

**Watch-items & limitations:**

- Image routing covers **pasted inline-byte images only** (PNG/JPEG/
  GIF/WebP) — uri-referenced files, PDFs, and tool-produced media stay
  inline: a PDF pasted into a glm session still 400s.
- No client-side fallback (deliberate — the plugin's fallback was
  sticky and landed on equally rate-limited models).
- Council custom **synthesis** prompts lose the report format on 3.0.9
  (#1974; unverified on 3.0.10) — not applicable here (seat prompts
  only); restore block in the 3a dossier §7.
- Rare init wedge (#1991, upstream, open): plugin loads but v2 init
  never runs — playbook in the 3a dossier §7.
- Plugin-API skew (host `@opencode-ai/plugin@1.17.13` vs slim's
  1.18.32): byte-identical shim, no risk; re-verified on 2.6.7 (the
  host SDK is unchanged at 1.17.13); future-bump checklist in the
  3a dossier §7.

## opencode standalone

The same `opencode` binary without the slim plugin.

| Dimension | Detail |
|---|---|
| Connection | Chat Completions via LiteLLM (the gateway config is opencode-level and applies unchanged) |
| Reasoning control | None — the model's default |
| Agents & delegation | opencode built-ins only — no slim roles, council, or presets |
| Web search | **Yes** — tinyfish (config-level, not plugin-level) |
| Image handling | deepseek: inline. glm: **400** — the save-and-delegate interception is plugin code; the `modalities` declaration makes the capability report honest, but only the plugin acts on it |
| Prompt caching | Provider cache, automatic |
| MCP & skills | None — no plugin, so no bundled skills; external bundles via 04 |
| Compaction | Summary-based |
| Sandbox | Permissions config |
| Updates | Locked — `update: "disable"` |
| Distinctive extras | Native subagents (task tool), shell, built-in language servers (`lsp: true`), Code Mode (`execute`), automations, worktrees, snapshots |

**Limitations:** no slim task tools, no advisory→observer chains —
everything the plugin adds is absent.

## Codex

`codex-cli` 0.180.0 (npm) — sandboxed agentic coding, no bundles.
*(0.180.0 reviewed live at the 2.6.9 bump: `--effort` now works in
`codex exec` (additive — the persistent `model_reasoning_effort`
config is unchanged); more Linux sandbox enforcement hardening; and
a new benign exec advisory — the default approval policy
(`on-request`) prints "configured to ask a human for approval" in
non-interactive exec,
where approvals are auto-rejected; the config deliberately leaves
the policy at the default (correct for interactive use) and the
smokes pass through it.)*

| Dimension | Detail |
|---|---|
| Connection | Responses API, bridged to Chat Completions by LiteLLM |
| Reasoning control | `model_reasoning_effort = "high"` (persistent) or the `/model` picker — glm `low`/`high`/`max` (official mapping; **`high` = enhanced — the deliberate, documented deviation from MaaS's `max` default**); verified to reach MaaS and differentiate thinking depth. deepseek: effort provider-ignored |
| Agents & delegation | **None** — `[agents] enabled = false`: multi-agent sends `type: "namespace"` tools that MaaS rejects |
| Web search | **No** — an OpenAI first-party backend service |
| Image handling | deepseek: inline. glm: **path-referenced** (catalog `input_modalities` — never inlined, no 400 possible), `view_image` gated, and the model can analyze image files via shell (verified: decoded a PNG pixel with python) |
| Prompt caching | Provider cache, automatic |
| MCP & skills | **Component defaults** (present without 04): Codex's own bundled skills. **External bundles** (companion skill, REA, drawio): none by default — via 04; REA ≈ 195k tokens if registered (measured — why the install is lean) |
| Compaction | Local summary (remote unsupported for MaaS), auto at ~90% of the context window |
| Sandbox | Bubblewrap (`read-only` / `workspace-write` / `danger-full-access`) + approval policies — the strictest of the five |
| Updates | Locked — `check_for_update_on_startup = false` |
| Distinctive extras | Unified exec (resumable commands), apply patch, `codex review`, session resume/fork/queue, non-interactive `codex exec` |

**Watch-items & limitations:**

- `image_generation` is default-on but unsupported here — fails
  cleanly against MaaS if invoked (no OpenAI images endpoint behind
  the gateway).
- Memories off (default).

## Claude Code

`claude` 2.1.357 — native Anthropic protocol end-to-end; the only tool
with explicit prompt caching. *(2.1.354–357 reviewed at the project
2.6.10 bump: the prompt-cache-miss-after-restart fix — the crown jewel
benefits, re-proven at 98.1% cache-read; NUL-byte and END_TURN-caps
fixes behind gateways; the Opus/Sonnet 5.6 model machinery — we pin
the aliases via ANTHROPIC_DEFAULT_*_MODEL, unaffected; 355–357 are
reliability-only upstream.)*

| Dimension | Detail |
|---|---|
| Connection | `/v1/messages` — LiteLLM's **native passthrough** (`custom_openai/` + `supported_endpoints` opt-in): the Anthropic body reaches MaaS's officially documented anthropic endpoint unchanged |
| Reasoning control | Picker/effort — **cosmetic for glm** on this endpoint (levels documented, no thinking-depth differentiation measured); deepseek defaults to `high` |
| Agents & delegation | **Subagents** — the client-side Explore/Agent tool works through the gateway; the `opus`/`sonnet`/`haiku` aliases are pinned via `ANTHROPIC_DEFAULT_*_MODEL` (required — unmapped aliases break subagents and background tasks on a gateway) |
| Web search | **No** — Anthropic server-side only; `WebFetch` works for known URLs |
| Image handling | deepseek: inline. glm: **400 + poisons later turns** — no per-model declaration (unlike opencode/codex/pi), and the refused image breaks subsequent requests until `/rewind` or `/clear`. Image work goes to deepseek |
| Prompt caching | **Explicit — works** (verified end-to-end; re-verified at the project 2.6.10 bump on claude 2.1.357 + litellm 1.115.0): system-block `cache_control` breakpoints survive the passthrough; MaaS honors them (≥ ~2,048-token prefixes); warm requests **~5× cheaper** ($0.0046 vs $0.0212 cold, 98.1% of the 15.7k prefix cache-read — the spend logs' `prompt_tokens` column aggregates cached tokens; the raw split is in the row's `metadata` jsonb, which flushes on a ~10s queue cadence) |
| MCP & skills | No component-bundled set; external bundles (companion skill, REA, drawio) none by default — via 04; ~3.2k tokens when registered (compact presentation — vs ~195k for the same REA in codex) |
| Compaction | Auto-compact (`context_management` beta) |
| Sandbox | Permission prompts + bash controls |
| Updates | Locked — `DISABLE_AUTOUPDATER=1` |
| Distinctive extras | Signed thinking blocks (officially documented on MaaS's anthropic endpoint); the model picker — gateway discovery (`claude-*` IDs) + `modelOverrides` anchors (`sonnet-5-5[1m]` → glm, `haiku-4-5[1m]` → deepseek) + the `availableModels` allowlist + `replaceBuiltInOptions` — shows exactly Default + the two gateway rows |

**Watch-items & limitations:**

- **Auto mode is disabled** (the allowlist's side effect) — manual
  permission prompts work normally; `CLAUDE_CODE_AUTO_MODE_MODEL` is
  the untested re-enable lever.
- Cross-turn thinking-signature replay untested; the documented
  auto-retry strips rejected signatures if the upstream refuses them.
- The anthropic endpoint's `cache_creation_input_tokens` never
  reports writes — judge caching by `cache_read_input_tokens`.

## Pi

`pi` 1.11.0 (npm `@earendil-works/pi-coding-agent`) — the minimal
harness: the leanest payloads and the best image handling.
*(1.11.0 reviewed live at the 2.6.11 bump: models.json gains optional
`type: classifier`/`type: image` entries — backward-compatible, our
LiteLLM provider's chat models unchanged; rendering/file-link/Unicode-
path fixes; the dev-managed self-updater delivered the pin version.)*

| Dimension | Detail |
|---|---|
| Connection | Chat Completions via LiteLLM (`openai-completions`) |
| Reasoning control | `/thinking` levels + `--model id:level` — glm `low`/`high`/`max`, default `high` (= enhanced — the documented deviation; pi's `medium` default 400s on MaaS, so `03d` writes it). deepseek: effort ignored |
| Agents & delegation | **None built in** — by design (pi "skips features like sub-agents"); third-party extensions exist |
| Web search | **None built in** — the `pi-web-access` extension + provider keys would be required |
| Image handling | deepseek: inline (declared `input`). glm: **placeholder, no 400** (TUI-only warning) — and the model can still analyze the file via bash (verified: glm decoded a PNG's dominant colors with PIL) — **the best of the five** |
| Prompt caching | Provider cache, automatic |
| MCP & skills | No component-bundled set; external bundles none by default — via 04; codemode exposure — schemas **not inlined** (~2.5k payload, the leanest; tools reached through codemode scripts) |
| Compaction | Built in, default on |
| Sandbox | Permission gates (`tool_call`/`tool_result`) |
| Updates | Locked — manual `pi update` only |
| Distinctive extras | Minimal core (read/bash/edit/write/grep/find/ls + codemode); per-model declarations (`input`, `reasoning`, `cost`) generated by `03d` from the gateway catalog (cost in USD per million tokens per the pi schema) |

**Watch-items & limitations:**

- glm thinking levels restricted to `low`/`high`/`max` (MaaS
  constraint — the `medium` default must stay overridden).
- No compat knobs set — the pi docs warn against enabling them
  speculatively; add one only on a concrete gateway error.
- Time-based off-peak pricing is not expressible in pi's cost schema
  (its `tiers` are request-size-based) — peak rates are used.
