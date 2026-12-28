# oh-my-coding-maas-gateway — Reference

Reference documentation for both humans and agents. For the install procedure and per-script details, see **[INSTALLATION.md](./INSTALLATION.md)**. For operational tasks (health checks, recovery, debugging), see
**[SKILL.md](./SKILL.md)**. For a human-friendly overview, see
**[README.md](./README.md)**. For a capability-and-limitation comparison of
the coding tools (opencode standalone vs + slim plugin, Codex, Claude Code,
Pi), see **[TOOLS.md](./TOOLS.md)**.

---

## Overview

### Key Contract

**Key configuration variables** (all live in `.env` unless noted;
`LITELLM_DISABLE_NO_REDIS_WARNING` is fixed in `docker-compose.yml`):

| Env var | Set by | Read by | Format | Rotate risk |
|---------|--------|---------|--------|------------|
| `HUAWEI_MAAS_API_KEY` | User (env var or prompt) | `bootstrap.sh`, `01_env.sh`, `02_litellm.sh`, `03a_opencode.sh` | Non-empty, no placeholders | Low — update `.env` + restart LiteLLM |
| `LITELLM_MASTER_KEY` | `01_env.sh` (auto or custom) | `03a-03d` via `helpers/keys.sh` | Must start with `sk-` | **High** — invalidates all virtual keys (`--force` to regenerate) |
| `LITELLM_SALT_KEY` | `01_env.sh` (auto or custom) | LiteLLM container | Random string | **High** — invalidates all virtual keys (`--force` to regenerate) |
| `DB_PASSWORD` | `01_env.sh` (auto or custom) | docker-compose, postgres | Random string | **High** — breaks DB auth if changed while the postgres volume exists (the volume keeps its first-init password; restore the old value or remove the volume — see Repair table. `--force` keeps it when the volume exists) |
| `GRAFANA_ADMIN_PASSWORD` | `01_env.sh` (auto or custom) | docker-compose, `05_validate.sh` | Random string | Low — changes dashboard login only |
| `PROMETHEUS_RETENTION` | `01_env.sh` (default `30d`) | docker-compose, 05_validate.sh | Prometheus duration (`Nd`/`Nh`/`Nw`) | None — config value |
| `HUAWEI_MAAS_ANTHROPIC_API_BASE` | `01_env.sh` (default `https://api-ap-southeast-1.modelarts-maas.com/anthropic`) | `01_env.sh`, `02_litellm.sh` | URL | None — config value |
| `HUAWEI_MAAS_API_BASE` | `01_env.sh` (default `https://api-ap-southeast-1.modelarts-maas.com/openai/v1`) | `01_env.sh`, `02_litellm.sh`, `03a_opencode.sh` (the direct provider's `baseURL` — a custom region reaches it since 2.6.13) | URL | None — config value |
| `BIND_ADDRESS` | `01_env.sh` (default `127.0.0.1`) | docker-compose | `127.0.0.1` or `0.0.0.0` | None — config value |
| `OPENCODE_VIRTUAL_KEY` | `03a_opencode.sh` (minted or reused) | `.env` (the credential record — 03a reads it back as its first reuse candidate), `05_validate.sh` (record + consistency) | LiteLLM virtual key (`sk-`) | Medium — re-run `03a_opencode.sh` to re-mint + re-record |
| `CODEX_VIRTUAL_KEY` | `03b_codex.sh` (minted or reused) | `.env` (03b's first reuse candidate), `05_validate.sh` | LiteLLM virtual key (`sk-`) | Medium — re-run `03b_codex.sh` |
| `CLAUDE_CODE_VIRTUAL_KEY` | `03c_claude_code.sh` (minted or reused) | `.env` (03c's first reuse candidate), `05_validate.sh` | LiteLLM virtual key (`sk-`) | Medium — re-run `03c_claude_code.sh` |
| `PI_VIRTUAL_KEY` | `03d_pi.sh` (minted or reused) | `.env` (03d's first reuse candidate), `05_validate.sh` | LiteLLM virtual key (`sk-`) | Medium — re-run `03d_pi.sh` |
| `LITELLM_UI_USERNAME` / `LITELLM_UI_PASSWORD` | User (one-time, via `/user/update`) | LiteLLM Admin UI login (DB-backed account; env-credential login disabled) | Email + strong password | Low — rotate via UI `/user/password/change` |
| `LITELLM_DISABLE_NO_REDIS_WARNING` | `docker-compose.yml` (fixed `true`) | LiteLLM container | `true` or unset | None — suppresses no-Redis banner for single-worker setup |

**Virtual keys (stored in tool config files and recorded in `.env` — the credential record):**

| Key | Minted by | Stored in | Tied to |
|-----|-----------|-----------|---------|
| opencode virtual key | `03a_opencode.sh` | `~/.config/opencode/opencode.json` (provider apiKey) | `LITELLM_MASTER_KEY` |
| Codex virtual key | `03b_codex.sh` | `~/.codex/.env` as `LITELLM_CODEX_API_KEY` | `LITELLM_MASTER_KEY` |
| Claude Code virtual key | `03c_claude_code.sh` | `~/.claude/settings.json` env block as `ANTHROPIC_AUTH_TOKEN` | `LITELLM_MASTER_KEY` |
| Pi virtual key | `03d_pi.sh` | `~/.pi/agent/models.json` (providers.LiteLLM.apiKey) | `LITELLM_MASTER_KEY` |

**Rules:**

- Single upstream key: `HUAWEI_MAAS_API_KEY` is the only MaaS key. The
  upstream rate-limit pool is per account per model — additional keys do
  not multiply quota (verified empirically; see
  `docs/review/archive/stage-1/1a-deployments.md`), so the multi-key vars
  (`HUAWEI_MAAS_API_KEY_COUNT`, `HUAWEI_MAAS_API_KEY_0..N`) are gone.
  Stale lines in an existing `.env` are dropped by the next `01_env.sh`
  run and flagged by `05_validate.sh`.

### Architecture

```
  Tools               LiteLLM (:4000)                  Huawei MaaS
  ─────               ───────────────                  ────────────

  opencode    ──→ /v1/chat/completions ──→ huawei_maas/ provider    ──→ /openai/v1/chat/completions
  Codex CLI   ──→ /v1/responses        ──→ huawei_maas/ provider    ──→ /openai/v1/chat/completions
  Claude Code ──→ /v1/messages         ──→ custom_openai/ provider ──→ /anthropic/v1/messages
  Pi agent    ──→ /v1/chat/completions ──→ huawei_maas/ provider    ──→ /openai/v1/chat/completions

  opencode: 8 agents, 2 presets (LiteLLM-Default default)
  Codex CLI: Responses API bridged to Chat Completions by LiteLLM
  Claude Code: Anthropic Messages API via the custom_openai/ native passthrough
  Pi agent: OpenAI Chat Completions API, all models from models.sh

  Each tool: separate virtual key (sk-...) · unlimited budget · all models
  LiteLLM: one deployment per model per format · PostgreSQL (internal :5432, not published)
  Models: glm-5.3 · deepseek-v4.1-flash-1214

  Observability: LiteLLM ──/metrics──→ Prometheus (:9090) ──→ Grafana (:3000)
```

### Endpoints

**LiteLLM Proxy (local):**

| Endpoint | URL | Auth |
|----------|-----|------|
| Proxy base | `http://127.0.0.1:4000` | Virtual key (`sk-...`) |
| Chat Completions | `http://127.0.0.1:4000/v1/chat/completions` | Virtual key |
| Responses API | `http://127.0.0.1:4000/v1/responses` | Virtual key |
| Anthropic Messages | `http://127.0.0.1:4000/v1/messages` | Virtual key |
| Admin UI | `http://127.0.0.1:4000/ui` | Admin account (DB-backed; credentials recorded as `LITELLM_UI_USERNAME`/`LITELLM_UI_PASSWORD`; env-credential login disabled) |
| Liveness | `http://127.0.0.1:4000/health/liveliness` | None |
| Health | `http://127.0.0.1:4000/health` | Master key |
| Metrics | `http://127.0.0.1:4000/metrics` | None (Prometheus format) |

**Observability (local):**

| Service | URL | Auth |
|----------|-----|------|
| Prometheus | `http://127.0.0.1:9090` | None (bound to localhost) |
| Grafana | `http://127.0.0.1:3000` | admin password (from .env) |

**Tool connections (what each tool points to):**

| Tool | Endpoint | API Format | Auth source |
|------|----------|------------|-------------|
| opencode (default) | `http://127.0.0.1:4000` → `/v1/chat/completions` | OpenAI Chat Completions | `~/.config/opencode/opencode.json` (provider apiKey) |
| opencode (direct preset) | `https://api-ap-southeast-1.modelarts-maas.com/openai/v1` | OpenAI Chat Completions | `~/.config/opencode/opencode.json` (provider apiKey) |
| Codex CLI | `http://127.0.0.1:4000/v1` → `/v1/responses` | OpenAI Responses (bridged to Chat Completions by LiteLLM) | `~/.codex/.env` (`LITELLM_CODEX_API_KEY`) |
| Claude Code CLI | `http://127.0.0.1:4000` → `/v1/messages` | Anthropic Messages | `~/.claude/settings.json` (env.ANTHROPIC_AUTH_TOKEN) |
| Pi agent | `http://127.0.0.1:4000/v1` → `/v1/chat/completions` | OpenAI Chat Completions | `~/.pi/agent/models.json` (providers.LiteLLM.apiKey) |

**Huawei MaaS upstream (remote):**

| Endpoint | URL | Auth |
|----------|-----|------|
| MaaS OpenAI-compatible | `https://api-ap-southeast-1.modelarts-maas.com/openai/v1/chat/completions` | MaaS API key (`Authorization: Bearer`) |
| MaaS Anthropic-compatible | `https://api-ap-southeast-1.modelarts-maas.com/anthropic/v1/messages` | MaaS API key (`x-api-key` or `Authorization: Bearer` — both official; this stack sends Bearer) |

### Scripts

| # | Script | Purpose |
|---|--------|---------|
| — | `bootstrap.sh` | End-to-end orchestrator: selection → core prereqs → dispatch steps → summary. Use --tool=all\|litellm\|opencode\|codex\|claude\|pi (comma-separated for combos) |
| 01 | `01_env.sh` | Generate `.env` with secrets + MaaS keys; configure git hooks |
| 02 | `02_litellm.sh` | Emit `configs/litellm/config.yaml` inline from the `models.sh` catalog + `.env`, then deploy Docker Compose |
| 03a | `03a_opencode.sh` | Install opencode v2 (via https://opencode.ai/v2/install, floor 2.6.0 — upgrades an older binary in place) + oh-my-opencode-slim plugin + mint key + write v2 config |
| 03b | `03b_codex.sh` | Install Codex CLI + mint key + write config + model catalog |
| 03c | `03c_claude_code.sh` | Install Claude Code CLI + mint key + write settings + disable VSCode ext |
| 03d | `03d_pi.sh` | Install Pi agent + mint key + write models.json |
| 04 | `04_skills_mcps.sh` | Install companion skill + agent tool bundles (REA, drawio) into detected coding agents — the opt-in installer under the lean-all default (--dry-run, --no-skill, --no-rea, --no-drawio, --yes, --refresh-only, --strict, --skip-<tool>); `--remove [--skill] [--rea] [--drawio] [--tool=LIST] [--purge]` = per-tool, per-bundle removal (interactive menu defaults to [none]); stale copies refreshed on re-run; exit 0 clean / 1 companion-strict-or-remove / 3 bundle issues without --strict |
| 05 | `05_validate.sh` | Validate all components incl. bundle registrations, section H (--litellm-only, --opencode-only, --codex-only, --claude-code-only, --pi-only for scoped checks; --skip-opencode, --skip-codex, --skip-claude-code, --skip-pi, --skip-bundles for partial runs) |
| — | *(removed 2026-12-18)* | `06_backup.sh` and `07_dashboard_shots.sh` removed for leanness — DB dumps are manual (see *Database dump & restore* below); dashboard validation is done by the user directly in Grafana |
| — | `update.sh` | Homologates the live stack to the repo's reviewed component versions (--check, --all, --dry-run, --no-validate, --selftest) — the coding tools pinned in helpers/versions.sh (OPENCODE/CODEX/CLAUDE_CODE/PI_VERSION), slim + bundle pins in versions.sh, Docker images by their compose pin; never upstream latest (upstream is shown dim, informational, as the review trigger). Shows the project version and a per-component current-vs-homologated table (Docker rows: current = the running container's tag, so an un-applied pin edit is visible). Groups into Coding Tools (opencode, slim, Codex, Claude Code, Pi — an opencode update re-runs `03a_opencode.sh`, with opencode ordered before slim: a slim update refuses when opencode < 2.6.0 unless opencode is updated in the same run; plus display-only bundle-pin drift rows for `rea-agents` and `@drawio/mcp` — never auto-updated, pins move via repo releases) and Infrastructure (LiteLLM, Grafana, Prometheus — update.sh applies the compose pin: pull + restart; PostgreSQL — pinned, display-only, never auto-updated). Never mutates repo files or commits (pins move via review commits); does not touch keys or passwords; pi's dev-managed self-updater delivers upstream latest (cannot pin). `--no-validate` skips the post-update validation offer (bootstrap.sh passes it — the pipeline's own 05 run is the single validation); the proceed-confirm honors AUTO_YES. `--selftest` runs the 19 decision-logic fixtures (no network) |
| — | `install-skill.sh` | Install any skill into all detected coding agents (--name=<name>, --source=<path-or-url>, --dry-run). Standalone utility, single SKILL.md only — not called by 04_skills_mcps.sh (which uses helpers/skills.sh directly, including directory bundles) |
| — | `helpers/prereqs.sh` | Shared prerequisite installation helpers (prereq_ensure_apt/bun/npm/docker/node_mcp — pi-managed Node trees excluded; npm_install_global writable-prefix-or-sudo shared by 03b/03c/03d/04), sourced by bootstrap.sh and steps 01–05 |
| — | `helpers/keys.sh` | Key resolution + virtual key minting (resolve_master_key, mint_or_reuse_key), MaaS key validation (validate_maas_key) |
| — | `helpers/common.sh` | Shared utilities (logging, prompts, is_interactive, run_filtered, run_with_spinner, source_env, retry_curl, strip_jsonc, mask_key, backup_with_prune) |
| — | `helpers/models.sh` | Model catalog (MODELS array, sourced by bootstrap.sh, 02_litellm.sh, 03d_pi.sh, 05_validate.sh). Also update `opencode.json.template` and `model_catalog.json` when adding models (the LiteLLM `config.yaml` is emitted inline from this catalog). Add to `REASONING_MODELS` if the model surfaces reasoning (`reasoning_effort` pass-through or thinking mode); add to `OFF_PEAK_PRICING` if it has off-peak pricing; add to `VISION_MODELS` if it accepts image input (set `modalities` to include `image` in `input` on its `opencode.json.template` entries). Update `configs/opencode/oh-my-opencode-slim.json.template` only if agents should use the new model. |
| — | `helpers/skills.sh` | Companion skill install/uninstall helpers for each agent tool + directory-based bundle install (per-file drift detection) |
| — | `helpers/mcp.sh` | Merge-safe MCP server registration per tool (opencode `.mcp.servers`, codex `[mcp_servers.*]` sentinel blocks, claude/pi `.mcpServers`); register/unregister/verify |
| — | `helpers/versions.sh` | The versions manifest — every pin with no native home (`SLIM_VERSION`, `OPENCODE_MIN_VERSION`, bundle pins `REA_AGENTS_VERSION` / `DRAWIO_MCP_VERSION` / `NODE_MCP_MIN_VERSION`; compose image tags stay compose-native in `docker-compose.yml`) + the component version table for the bootstrap install summary (`show_installed_versions`) |

### Models

| Name | Input/Output | RPM | Cost (in/out per token) | Cache hit | Vision |
|------|-------------|-----|------------------------|----------|--------|
| `glm-5.3` | 1M/128K | 100 | $1.400 / $4.400 × 10⁻⁶ | $0.260 × 10⁻⁶ | — |
| `deepseek-v4.1-flash-1214` | 1M/384K | 100 | $0.300 / $1.200 × 10⁻⁶ | $0.006 × 10⁻⁶ | ✓ |

RPM/TPM are per **account** per model (one shared pool — verified
empirically; see `docs/review/archive/stage-1/1a-deployments.md`), with a 4 QPS
burst cap on top.

**Pricing notes:**
- Pricing, context limits, capability flags, and off-peak rates come from LiteLLM's native `huawei_maas/` cost map for the OpenAI-format deployments. The Anthropic `claude-*` passthrough deployments carry the same values in a manual `model_info` block. Exception: `deepseek-v4.1-flash-1214` is in `COST_MAP_PENDING_MODELS` (models.sh) — the installed LiteLLM (1.115.x) does not ship its cost-map row yet, so its OpenAI deployment carries a full `model_info` too (removed when a litellm bump ships the row).
- Off-peak for deepseek-v4.1-flash-1214 at 50% of peak (peak cache-read `6e-9`, off-peak cache-read `3e-9`): peak = workdays 09:00–12:00 and 14:00–18:00 Beijing time; off-peak = all other hours plus weekends (and Chinese public holidays — inexpressible in LiteLLM's weekday schema, matching upstream's own cost-map encoding). GLM-5.3 has flat pricing (no time-based differential).
- Cache hit pricing applies to both models.
- Source: [Huawei MaaS pricing](https://support.huaweicloud.com/intl/en-us/price-maas/price-maas-0002.html)

**Multimodal usage:** deepseek-v4.1-flash-1214 accepts image input (JPEG, PNG,
GIF, WebP) — the first multimodal model in the stack. OpenAI-format requests
pass images as `image_url` content blocks; Anthropic-format requests pass
them as base64 `image` source blocks. Both paths are verified end-to-end
through the gateway (the LiteLLM bridge translates correctly). opencode,
Codex CLI, Claude Code CLI, and Pi agent can attach images where the tool
supports it.

### Core Rules

- Never commit `.env` or real keys
- Never change `LITELLM_SALT_KEY` after virtual keys exist
- Model names are case-sensitive — must match MaaS console exactly
- Config is generated by `02_litellm.sh` — never edit `configs/litellm/config.yaml` directly
- Master key is admin-only — opencode, Codex CLI, Claude Code CLI, and Pi agent use separate virtual keys
- LiteLLM baseURL is SDK-dependent: raw OpenAI-compatible clients (Codex, Pi) require `http://127.0.0.1:4000/v1`; the openai-compatible ai-sdk (opencode) and Anthropic-format clients (Claude Code) use `http://127.0.0.1:4000` (no `/v1`)
- MaaS region-locked to `ap-southeast-1`

---

## Agent Tool Bundles

`04_skills_mcps.sh` installs the **additional** bundles (soft-fail):
the companion skill, REA, and drawio. **No tool carries external
bundles by default** (user directive 2026-12-16) — 04 is the sole
installer for additional skills and MCP servers, and the validator
(05, section H) verifies each registered tool while passing
cleanly-absent ones. A component's **own bundled defaults are part of
that component and remain** (user clarification 2026-12-18): slim
ships ~11 skills (ai-estimates, clonedeps, codemap, deanchor,
deepwork, oh-my-opencode-slim, reflect, simplify, step-back,
verification-planning, worktrees — advertised via `autoinvoke_skills`
unset) plus the explorer agent's plugin-default MCPs
`[context7, gh_grep]`; Codex ships its own bundled skills. Tool
installs (03a–03d) stay lean; external bundles are added on demand via
04 (per-tool uninstall arrives with the stage-4 04 rework). Versions are pinned in `helpers/versions.sh`
(`REA_AGENTS_VERSION`, `DRAWIO_MCP_VERSION`, `NODE_MCP_MIN_VERSION`).

| Bundle | MCP server | Skill | What it does |
|--------|-----------|-------|--------------|
| **REA** (`rea-agents`) | `rea setup` writes its own registration (pinned absolute Node + binary paths) per tool; a rea version change forces re-registration for every tool | `reverse-engineer-anything` (installed by REA) | Reverse-engineering: native binaries, JS/Electron apps, .NET, APKs, captures. Analysis runs locally. |
| **drawio** (`@drawio/mcp`) | Registered by `helpers/mcp.sh` with absolute Node + entry-script paths | `drawio` (vendored in `skills/drawio/`) | Diagramming: `.drawio` files, Mermaid/CSV import, editor links. |

Per-tool registration targets: opencode `~/.config/opencode/opencode.json`
(`.mcp.servers`), codex `~/.codex/config.toml` (`[mcp_servers.*]`, sentinel-managed),
claude `~/.claude.json` (`.mcpServers`), pi `~/.pi/agent/mcp.json`
(`.mcpServers`). Node ≥22.23.4 is ensured via NodeSource when either bundle
runs (pi-managed Node trees are excluded from resolution — bundles never
install into pi's versioned dirs); registrations pin absolute Node paths so
agent-runtime PATH (e.g.
pi's bundled Node) cannot break them. Analysis engines (Ghidra, IDA, JADX,
Kuna) are deliberately **not** installed — bring your own; static
JS/Electron/.NET analysis works without them.

### Data-flow audit (local-only contract)

The only data destination is the model, via the LiteLLM proxy. Verified
egress paths:

| Path | Direction | Content | Verdict |
|------|-----------|---------|---------|
| REA analysis | local → agent context | Decompiled code, evidence — sent to the model via LiteLLM (the sanctioned destination) | ✓ by design |
| REA package install/update | npm registry → machine | Package downloads (inbound only); REA has no telemetry | ✓ |
| drawio diagram links | machine → browser | Diagram compressed into the URL **fragment** — fragments are never sent in HTTP requests; opening the link loads the draw.io editor JS from `app.diagrams.net`, which reads the fragment client-side (user-accepted trade-off) | ⚠ accepted |
| drawio shape search (`find-shapes.js`) | machine → `icons.diagrams.net` / jsdelivr CDN | Icon-name query terms only (e.g. `aws lambda`) — never file content; avoidable by not using shape search | ⚠ minor, documented |
| npm/NodeSource installs | registry → machine | Build-time package fetches, not user-data egress | ✓ |
| Hosted `mcp.draw.io` App Server | — | **Excluded** — the cloud MCP option is never configured | ✓ by exclusion |

### Bundle lifecycle

- Install/refresh: `./scripts/04_skills_mcps.sh --yes` (all bundles) or
  granular `--no-rea` / `--no-drawio` / `--no-skill`.
- Updates: `update.sh` calls `04_skills_mcps.sh --refresh-only` — refreshes
  only already-registered bundles, never adds declined ones.
- Health: `./scripts/05_validate.sh` section H (registrations, skills, Node
  version, TOML parse, `rea doctor`); `rea doctor --json` directly for REA.
- Remove (per-tool, per-bundle): `./scripts/04_skills_mcps.sh --remove
  --rea --tool=codex` — the granular lifecycle path (`--purge` adds the
  npm globals, only when no tool still registers the bundle).
- Uninstall (both bundles at once): `uninstall.sh --bundles --tool=<t>`
  removes all bundle artifacts from one tool; full uninstall runs
  `rea uninstall` (global) + npm cleanup.
  NodeSource Node is intentionally left installed (shared with tools).

## LiteLLM

`configs/litellm/config.yaml` is generated by `02_litellm.sh` from `.env`.
Never edit it directly — change `.env` and re-run `02_litellm.sh`.

The file is written mode `644` (not `600`): the LiteLLM image (v1.111+) runs as
non-root UID 65532 and must read the bind-mounted config. It holds no secrets —
all keys use `os.environ/` indirection, injected via the compose `env_file`. No
custom entrypoint script is shipped: the former wrapper's `sed` was a no-op since
v1.97.0, and v1.113.1 moved the real entrypoint, so the image entrypoint runs
directly.

### config.yaml Structure

```yaml
model_list:
  # ── OpenAI deployments (for opencode + Codex CLI) ──
  - model_name: glm-5.3                    # base name
    litellm_params:
      model: huawei_maas/glm-5.3           # native openai_like provider prefix
      api_base: os.environ/HUAWEI_MAAS_API_BASE
      api_key: os.environ/HUAWEI_MAAS_API_KEY
      use_chat_completions_api: true       # bridge Responses → Chat Completions (for Codex CLI)
      tpm: 2000000
      rpm: 100
    model_info:
      logo_url: "https://…/Huawei_Standard_logo.svg/…png"  # display-only icon override
    # No pricing/limits model_info: the native huawei_maas/<model> cost-map
    # entry supplies pricing, context limits, capability flags, and
    # off-peak rates. logo_url is display-only (the Admin UI derives the
    # provider icon from the model prefix; huawei_maas has no shipped icon).

  # ── Anthropic deployments (for Claude Code CLI) ──
  - model_name: claude-glm-5.3             # claude- prefix
    litellm_params:
      model: custom_openai/glm-5.3         # + the passthrough opt-in below
      api_base: os.environ/HUAWEI_MAAS_ANTHROPIC_API_BASE
      api_key: os.environ/HUAWEI_MAAS_API_KEY
      tpm: 2000000
      rpm: 100
    model_info:                            # manual — LiteLLM has no custom_openai/<model> cost map
      logo_url: "https://…/Huawei_Standard_logo.svg/…png"  # display-only icon override
      supported_endpoints: ["/v1/chat/completions", "/v1/messages"]  # native /v1/messages passthrough opt-in
      cache_control_ttl: true              # keep cache_control intact — enables Claude Code prompt caching
      max_tokens: 128000                   # max output (LiteLLM cost-map semantics)
      max_input_tokens: 1000000
      max_output_tokens: 128000
      input_cost_per_token: 0.0000014
      output_cost_per_token: 0.0000044
      cache_read_input_token_cost: 0.00000026
      mode: chat
      supports_function_calling: true
      supports_prompt_caching: true
      supports_reasoning: true
      supports_vision: false
      description: "glm-5.3 on Huawei Cloud MaaS"
      organization: Huawei Cloud

litellm_settings:
  num_retries: 3
  request_timeout: 600
  stream_timeout: 60
  drop_params: True
  callbacks: ["prometheus"]
  prometheus_initialize_budget_metrics: true
  require_auth_for_metrics_endpoint: false
  ui_theme_config:                         # Admin UI branding (Huawei logo)
    logo_url: "https://upload.wikimedia.org/wikipedia/en/thumb/0/04/Huawei_Standard_logo.svg/3840px-Huawei_Standard_logo.svg.png"
    favicon_url: "https://upload.wikimedia.org/wikipedia/en/thumb/0/04/Huawei_Standard_logo.svg/3840px-Huawei_Standard_logo.svg.png"

router_settings:
  routing_strategy: simple-shuffle          # upstream is the rate-limit enforcer (--routing-strategy= override)
  num_retries: 2                           # 3 attempts max — more retries only amplify upstream 429 storms
  cooldown_time: 5                         # bounds any cooldown blast radius (inert for 429s: lone-deployment protection)
  allowed_fails: 1                         # non-429 failures before cooldown (5s window)
  enable_pre_call_checks: true             # pre-call context-window filtering (NOT a tpm/rpm control)

general_settings:
  database_connection_pool_limit: 10
  database_connection_timeout: 60
  allow_client_side_credentials: true
  disable_env_credential_login: true      # env-credential login disabled; master key cannot sign in to the Admin UI
  background_health_checks: true           # periodically health-check all deployments
  health_check_interval: 300               # seconds between background health checks
  disable_error_logs: True                 # LLM exceptions stay out of the DB
  disable_pre_routing_error_logs: True     # rejected-request rows stay out of the DB
  spend_logs_metadata_fields:              # slim new spend-log rows
    exclude: [model_map_information]       # the ~9.6 KB deployment map otherwise copied per row
  maximum_spend_logs_retention_period: "30d"   # enables the cleanup job
  maximum_spend_logs_cleanup_cron: "0 4 * * *" # 04:00 UTC daily
  maximum_health_check_retention_period: "7d"  # HealthCheckTable retention
```

### Provider Types

Two provider types, each pointing to a different Huawei MaaS endpoint:

- **OpenAI format** — routes to LiteLLM's native `huawei_maas/` provider (the
  `openai_like` registry). Its built-in cost map supplies pricing, context
  limits, capability flags, and off-peak rates, so these deployments carry
  no pricing/limits `model_info` — only the display `logo_url`. The upstream
  endpoint is `HUAWEI_MAAS_API_BASE`, authenticated
  with `HUAWEI_MAAS_API_KEY`.
- **Anthropic format** — routes to the `custom_openai/` provider with the
  native `/v1/messages` passthrough opted in via `supported_endpoints`: the
  Anthropic request body reaches MaaS's documented anthropic endpoint
  unchanged (`cache_control` breakpoints survive → Claude Code prompt
  caching works). LiteLLM does not know this provider, so each deployment
  carries manual `model_info` (pricing, limits, capability flags,
  off-peak).

| Provider | Prefix | MaaS Endpoint | Auth Header | Used by |
|----------|--------|---------------|-------------|---------|
| OpenAI | `huawei_maas/` | `/openai/v1/chat/completions` | `Authorization: Bearer` | opencode, Codex CLI |
| Anthropic | `custom_openai/` | `/anthropic/v1/messages` | `Authorization: Bearer` | Claude Code CLI |

### Dual-Format Deployments

Each model has 2 deployments (one per format — OpenAI and Anthropic) so all
four tools can use the same underlying MaaS models:

| Type | `model_name` | Provider model | Example |
|------|------------|----------------|---------|
| OpenAI | `{model}` | `huawei_maas/{model}` | `glm-5.3` → `huawei_maas/glm-5.3` |
| Anthropic | `claude-{model}` | `custom_openai/{model}` + passthrough opt-in | `claude-glm-5.3` → `custom_openai/glm-5.3` |

The `claude-` prefix on Anthropic `model_name` avoids routing conflicts.
LiteLLM routes by `model_name`, not by request format. Without the prefix,
a `/v1/messages` request could hit the OpenAI deployment, triggering a broken
Anthropic→OpenAI→Anthropic translation that drops content. The claude-*
deployments use `custom_openai/` + `model_info.supported_endpoints`
(containing `/v1/messages`) — LiteLLM's **native passthrough**: the
Anthropic body is forwarded unchanged to MaaS's anthropic endpoint
(`cache_control` breakpoints survive → Claude Code prompt caching works).

**Provider display note** (re-verified at the 2.6.5 polish pass): the Admin
UI derives each model's provider icon and text from the
`litellm_params.model` prefix, so the `claude-*` rows read
`custom_openai/…` — accurate (they route via the `custom_openai/`
provider's native `/v1/messages` passthrough to Huawei's Anthropic
endpoint) but generic. The per-model `model_info.logo_url` (Huawei logo)
is the supported override and is set on all four deployments; the prefix
text itself is not config-changeable (only a custom UI build could relabel
it — deliberately not pursued; see
`docs/review/archive/stage-1/1c-ui-info.md`).

### OpenAI Bridge

`use_chat_completions_api: true` on OpenAI deployments tells LiteLLM to bridge
Responses API → Chat Completions. This lets Codex CLI use `/v1/responses`
(which LiteLLM converts to `/v1/chat/completions` before forwarding to MaaS).

### Load Balancing

One MaaS API key → one deployment per model per format. LiteLLM routes by
`model_name`, so each name (`glm-5.3`, `claude-glm-5.3`, …) has exactly one
deployment — there is no cross-deployment spreading, and the strategy is
`simple-shuffle` (LiteLLM's default): **the upstream is the rate-limit
enforcer**. Huawei enforces **one RPM/TPM pool per model per account** —
shared across all keys, sub-accounts, and endpoints (verified empirically;
see `docs/review/archive/stage-1/1a-deployments.md`) — plus a 4 QPS burst cap and
stability protection (`ModelArts.81111`) that engages on 429 storms.

Total deployments: 2 models × 2 formats = 4.

Each deployment declares the full account pool (`rpm: 100`,
`tpm: 2000000`) as metadata — the Admin UI displays it, and it would
matter under TPM-aware strategies or
`optional_pre_call_checks: [enforce_model_rate_limits]`. A model's two
deployments (OpenAI + Anthropic formats) share the same upstream pool:
simultaneous max use of both formats can exceed it and draws tolerated
upstream 429s — unusual in practice, since tools use one format at a time.

Failure behavior (deliberate, per the 1b review): requests that exceed the
upstream caps surface as 429s to the client after `num_retries: 2` — the
router does not shed load locally, and the lone deployment is never
benched for 429s (LiteLLM's lone-deployment protection; no rate-limit
`allowed_fails_policy` is set — any value would bypass the protection and
turn bursts into cooldown outages, empirically shown in the 1b dossier).
`cooldown_time: 5` bounds any non-429 cooldown to 5 s.
`enable_pre_call_checks` filters context-window overflows only — it is
not a tpm/rpm control.

**Worker caveat**: keep `NUM_WORKERS` unset (1 worker, the image default).
Router state is per worker process; with N workers and no Redis, each
tracks usage independently and can admit up to N× the declared ceiling
against the real account pool. Redis (phase 1e decision) would be
required to scale workers safely.

### Redis

Not deployed — deliberate (1e review). LiteLLM's rule: "Use Redis when
you run more than one worker process, either through `--num_workers` or
multiple replicas." This stack runs a single instance with one worker,
so nothing degrades without it: rate limits, budgets, cooldowns, and
scheduled jobs all execute correctly in the single process, and
spend-log cleanup coordinates through the `LiteLLM_ScheduledJobRun`
Postgres table (the documented Redis-free exception).
`LITELLM_DISABLE_NO_REDIS_WARNING: true` (compose) hides the Admin UI
banner — docs-sanctioned for deliberate single-worker deployments.

Response caching is not enabled: exact-match caches key on the whole
request hash (any conversation change is a miss — useless for coding
agents), and semantic caching is documented to replay stale responses on
agentic traffic (tool-call loops). The savings layer that fires for
coding agents is provider-side prompt caching (stable prefix → `cache_read` at
18.6% of input price for glm, ~2% for deepseek — see TOOLS.md), already
active and priced correctly.

**Add Redis when any of these fires** (each maps to a documented
failure without it):

1. `NUM_WORKERS > 1` or a second replica — rate limits/budgets/cooldowns
   split per worker; scheduled jobs multi-run (the primary trigger).
2. Semantic caching adopted (Redis outright — and even then agentic keys
   must be excluded).
3. Shared exact-match response caching across workers.
4. ~1K RPS or 10+ instances → the Redis transaction buffer for spend
   writes.
5. Multi-pod background-job election without `LITELLM_JOB_ROLE`.

### Deliberately not enabled

Reviewed and skipped with reasoning (1e/1f dossiers):

- **Response caching** — see the Redis section above (useless for
  agentic traffic; semantic mode actively harmful).
- **Rust `/v1/messages` fast-path** (`LITELLM_RUST_FIRST`) — serves only
  `/v1/messages` (our traffic is `/chat/completions`); its admission rule
  requires Anthropic/Azure/Bedrock/Vertex providers, ambiguous for our
  `custom_openai/`-prefixed Huawei deployments. Zero value + risk.
- **`proxy_batch_write_at`** — default 10 s is fine at ~3K
  requests/day; graceful shutdown flushes the buffer.
- **`/model/deprecations`** as a check — empty for `huawei_maas` models
  (no catalog retirement dates); becomes useful only with manual
  `model_info.deprecation_date` annotations.
- **Spend/health alerting** — skipped for now; to add later: put
  `SLACK_WEBHOOK_URL` in `.env`, then add to `general_settings`:
  `alerting: ["slack"]`, `alerting_threshold: 300`,
  `spend_report_frequency: "7d"`, an `alert_types` allowlist, digest mode
  for `llm_too_slow`, and `litellm_settings.redact_messages_in_exceptions:
  true` (alerts otherwise include message content). Works without Redis
  at 1 worker.

### model_info

The Anthropic-format (`claude-*`) passthrough deployments carry manual
`model_info` — LiteLLM has no `custom_openai/<model>` cost-map entry, so pricing,
limits, capability flags, and off-peak rates must be declared. The
OpenAI-format deployments use the native `huawei_maas/` cost map for all of
that; their `model_info` carries only the display `logo_url`. The fields
below describe the manual block:

| Field | Purpose |
|-------|---------|
| `logo_url` | Display-only: per-model provider-icon override in the Admin UI (preferred over the prefix-derived icon — `huawei_maas` and `custom_openai` ship no icon, so the prefix-derived one is generic) |
| `max_tokens` | Max output tokens (LiteLLM cost-map semantics — mirrors the native `huawei_maas/*` rows; not the context window) |
| `max_input_tokens` | Input token limit (the context window) |
| `max_output_tokens` | Output token limit |
| `input_cost_per_token` | Cost per input token (USD) |
| `output_cost_per_token` | Cost per output token (USD) |
| `cache_read_input_token_cost` | Cost per cached input token on cache hit (USD) |
| `cache_creation_input_token_cost` | Cost per token for cache creation (USD) |
| `off_peak_pricing` | Nested block with discounted off-peak rates (`hours_utc`, `input_cost_per_token`, `output_cost_per_token`, `cache_read_input_token_cost`) — present only for models with off-peak pricing |
| `mode` | Model mode (always "chat") |
| `supports_function_calling` | Whether function calling is supported |
| `supports_prompt_caching` | Whether prompt caching is supported |
| `supports_reasoning` | Whether the model surfaces reasoning (reasoning_effort pass-through or thinking mode) |
| `supports_vision` | Whether the model accepts image input (multimodal) |
| `supports_assistant_prefill` | Whether the upstream supports assistant prefill — emitted only when true (mirrors the native rows; absent = false) |
| `description` | Human-readable model description |
| `organization` | Provider organization name |

### Settings

| Setting | Value | Purpose |
|---------|-------|---------|
| `num_retries` | 3 | Proxy-level retry default; cross-deployment failover is governed by `router_settings.num_retries` |
| `request_timeout` | 600 | Full request timeout (10 min) |
| `stream_timeout` | 60 | TTFT timeout (60s) |
| `drop_params` | `True` | Drop unsupported params instead of erroring |
| `callbacks` | `["prometheus"]` | Enable Prometheus metrics export |
| `prometheus_initialize_budget_metrics` | true | Emit budget metrics for all keys |
| `require_auth_for_metrics_endpoint` | false | Allow unauthenticated `/metrics` |
| `ui_theme_config` | Huawei logo URLs | Brand the Admin UI (logo + favicon) |
| `router_settings.routing_strategy` | `simple-shuffle` | Routing strategy — the upstream is the rate-limit enforcer (override with `--routing-strategy=`) |
| `router_settings.num_retries` | 2 | Router-level retries (3 attempts max) — with one deployment per model_name, more retries only amplify upstream 429 storms |
| `router_settings.cooldown_time` | 5 | Seconds to cool down a benched deployment; inert for 429s (lone-deployment protection — no rate-limit policy set) |
| `router_settings.allowed_fails` | 1 | Non-429 failures before cooldown (window = `cooldown_time`) |
| `router_settings.enable_pre_call_checks` | `true` | Pre-call context-window filtering. Oversized prompts fail fast with a context-window error instead of going upstream. NOT a tpm/rpm control |
| `general_settings.trusted_proxy_ranges` | `[]` | Direct connections (localhost-bound): activates the per-source failed-login limiter; `[]` is the documented value — not `["127.0.0.1/32"]` (that would trust `X-Forwarded-For`) |
| `general_settings.database_connection_pool_limit` | 10 | Max PostgreSQL connection pool size |
| `general_settings.database_connection_timeout` | 60 | DB connection acquisition timeout (seconds) |
| `general_settings.disable_error_logs` | `True` | Keep LLM exceptions out of the DB (container logs / Prometheus instead) |
| `general_settings.disable_pre_routing_error_logs` | `True` | Keep rejected-request rows out of the DB |
| `general_settings.spend_logs_metadata_fields` | `{exclude: [model_map_information]}` | Slim new spend-log rows — the deployment map (~9.6 KB) is otherwise copied into every row's metadata |
| `general_settings.maximum_spend_logs_retention_period` | `"30d"` | Spend-log retention; enables the opt-in cleanup job (without it nothing is ever deleted) |
| `general_settings.maximum_spend_logs_cleanup_cron` | `"0 4 * * *"` | Cleanup schedule (04:00 UTC daily) |
| `general_settings.maximum_health_check_retention_period` | `"7d"` | HealthCheckTable retention (never self-cleans otherwise) |
| `general_settings.allow_client_side_credentials` | true | Allow client-side credential pass-through |
| `general_settings.disable_env_credential_login` | true | Env-credential login disabled — the master key cannot sign in to the Admin UI; use the DB-backed admin account |
| `general_settings.background_health_checks` | true | Periodically health-check all deployments |
| `general_settings.health_check_interval` | 300 | Seconds between background health checks |

### Virtual Keys

Four virtual keys, all minted via `helpers/keys.sh` and tied to
`LITELLM_MASTER_KEY`. Changing the master key invalidates all virtual keys.

| Alias | Minted by | Stored in | Budget | Scope |
|-------|-----------|-----------|--------|-------|
| `opencode` | `03a_opencode.sh` | `~/.config/opencode/opencode.json` (provider apiKey) | Unlimited | All models |
| `codex` | `03b_codex.sh` | `~/.codex/.env` (`LITELLM_CODEX_API_KEY`) | Unlimited | All models |
| `claude-code` | `03c_claude_code.sh` | `~/.claude/settings.json` (env.ANTHROPIC_AUTH_TOKEN) | Unlimited | All models |
| `pi` | `03d_pi.sh` | `~/.pi/agent/models.json` (providers.LiteLLM.apiKey) | Unlimited | All models |

Each installer probes its own config file for an existing valid key first
(tool-specific path) and reuses it. Otherwise it calls `mint_or_reuse_key`
from `helpers/keys.sh`, which rotates: it mints a new key for the alias,
then deletes the previous key with that alias (found via `/key/list` +
`/key/info` lookup). The mint happens before the delete, so a working key
always exists.

### Observability

LiteLLM exposes a `/metrics` endpoint (Prometheus format; it 307-redirects
to `/metrics/` — use `curl -L` for manual scraping). Prometheus scrapes it
every 15s. Grafana visualizes the data with a pre-provisioned dashboard.

| Service | Port | Purpose |
|---------|------|---------|
| Prometheus | 9090 | Metrics storage + querying |
| Grafana | 3000 | Dashboard visualization (admin login required) |

Prometheus TSDB retention is configurable via `PROMETHEUS_RETENTION` in `.env`
(default: `30d`).

**Dashboard** (`configs/grafana/dashboards/main.json`) — 43 panels (7 row
headers + 36 visualization panels) across 7 sections, default 1h time
window, 30s refresh:

1. **At-a-glance** — Error % ($window), Models Healthy, Active Requests, Spend (time range), RPS, RPM, TPS, TPM (8 stat panels)
2. **Errors & Health** — Total Requests (time range), Successful Requests (time range), Failed Requests (time range), Errors by model, 429s to clients by model, Error status codes (pie), Deployment state (state-timeline) (7 panels)
3. **Rate Limits & Capacity** — RPM by model, TPM by model, Deployment RPM limits, Deployment TPM limits (4 panels)
4. **Latency** — Time to first token (P95, s), Time per output token (P95, s), End-to-end latency (P95, s), LLM API latency (P95, s), Proxy overhead (P95, s), Queue wait (P95, s) (6 timeseries)
5. **Tokens** — Input tokens/min, Cached input tokens/min, Output tokens/min, Reasoning tokens/min (4 timeseries)
6. **Cache** — Provider cache hit ratio (input tokens), Cache misses/min (2 panels)
7. **Cost & Budget** — Total cost, Cost per model, Spend rate, Spend by tool (pie), Spend by tool × model (table) (5 panels)

Variables: `$model` (filter by model), `$provider` (filter by openai/anthropic),
`$window` (rate window: 1m/5m/15m/1h, default 15m), plus an **ad-hoc
filter** (filter every panel by any label interactively — e.g.
`api_key_alias=opencode`, `status_code=429`).

### Exploring metrics

The dashboard covers the standing questions; Grafana **Explore**
(`http://127.0.0.1:3000/explore`, same login) answers ad-hoc ones. The
dashboard's ad-hoc filter variable re-filters every panel without
touching queries.

**Metric families** (semantics verified against the v1.113.2 source in
the 2b review — `docs/review/archive/stage-2/2b-grafana-dashboard.md`;
re-verified live on v1.115.0 at the 2.6.7 bump — all 20 dashboard
families still export series):

| Family | What it measures | Key labels |
|--------|------------------|------------|
| `litellm_proxy_total_requests_metric_total` | LLM inference requests (success + client-side failures; NOT management routes) | `requested_model` (model group), `api_key_alias`, `status_code` |
| `litellm_deployment_success/failure_responses_total` | per-deployment upstream responses (failures carry `exception_status`) | `litellm_model_name`, `api_key_alias` |
| `litellm_spend_metric_total` | USD spend per request | `model`, `api_key_alias` |
| `litellm_input/output/total_tokens_metric_total` | token counters | `model`, `api_key_alias` |
| `litellm_input_cached_tokens_metric_total` | **provider prompt-cache reads** (the caching layer that fires for coding agents) | `model` |
| `litellm_cache_hits/misses_metric_total` | LiteLLM's *response cache* — deliberately not deployed (1e); misses ≈ all requests | `model` |
| `litellm_request_total_latency_metric` + 5 more histograms | end-to-end, LLM API, TTFT (streaming only), overhead, queue wait, per-output-token — all **seconds** | `model` / `litellm_model_name` |
| `litellm_deployment_state` | 0 = healthy, 1 = partial, 2 = complete outage (request-driven) | `litellm_model_name` |
| `litellm_deployment_rpm/tpm_limit` | the config-declared limits | `litellm_model_name` |
| `litellm_deployment_cooled_down_total` | cooldown events (flat = the 1b protection holding) | `litellm_model_name`, `exception_status` |

**Query cookbook** (paste into Explore; when using curl, always URL-encode
via `--data-urlencode -G` — raw parentheses return empty results silently):

```promql
# Spend per tool this week
sum by (api_key_alias) (increase(litellm_spend_metric_total[$__range]))

# Error rate per model (last 15m, %)
100 * sum by (requested_model) (rate(litellm_deployment_failure_responses_total[15m]))
  / (sum by (requested_model) (rate(litellm_deployment_success_responses_total[15m]))
  + sum by (requested_model) (rate(litellm_deployment_failure_responses_total[15m])))

# Provider prompt-cache hit ratio (input tokens)
sum by (model) (rate(litellm_input_cached_tokens_metric_total[15m]))
  / sum by (model) (rate(litellm_input_tokens_metric_total[15m]))

# P95 end-to-end latency per model
histogram_quantile(0.95, sum by (le, model) (rate(litellm_request_total_latency_metric_bucket[15m])))

# Requests by status code (exclude the internal health checks)
sum by (status_code) (increase(litellm_proxy_total_requests_metric_total{api_key_alias!="litellm-internal-health-check"}[$__range]))
```

**Verification quick-checks** (2a kit): `up` (both targets = 1), the
freshest sample timestamp of any metric vs `date -u` (should be seconds
apart), and `/api/v1/status/tsdb` for the series count.

### Container Security

All 4 Docker services run with container hardening:

| Setting | Value | Purpose |
|---------|-------|---------|
| `init` | `true` | PID 1 signal handling via tini (graceful shutdown) |
| `security_opt` | `no-new-privileges:true` | Prevents privilege escalation inside containers |
| `cap_drop` | `ALL` | Drops all Linux capabilities |

The PostgreSQL container adds back only the capabilities it needs for
startup: `CHOWN`, `SETUID`, `SETGID`, `DAC_OVERRIDE`, `FOWNER`.



---

## opencode

**Connection:** opencode → `/v1/chat/completions` → `huawei_maas/` provider → `/openai/v1/chat/completions`

opencode connects to LiteLLM via the OpenAI Chat Completions API. The
`oh-my-opencode-slim` plugin (installed via `bunx`) configures 2 presets and
agent→model mappings. opencode v2's built-in language servers are enabled
with `lsp: true` (set explicitly in the template — the schema: "Enable
built-in language servers or configure server overrides"; the slim
installer also enables it, so the explicit key ends the per-install
config rewrite); MCP servers live under `mcp.servers`. Updates are
locked: `update: "disable"` (opencode) and `autoUpdate: false`
(slim) — components update only with the whole stack via
`update.sh`.

### Config Files

| File | Purpose |
|------|---------|
| `~/.config/opencode/opencode.json` | Provider config (LiteLLM + Huawei-MaaS direct), API key, MCP servers (`.mcp.servers` — when installed via `04_skills_mcps.sh`), `agents.<id>.disabled`, ordered `permissions` array, `websearch.provider` |
| `~/.config/opencode/oh-my-opencode-slim.json` | Plugin config: presets, agents, council |

The `LiteLLM` provider uses `@ai-sdk/openai-compatible` with
`baseURL: http://127.0.0.1:4000`. Models use base names (e.g., `glm-5.3`)
without provider prefix — the preset name (`LiteLLM/` vs `Huawei-MaaS/`)
determines routing.

### Plugin: oh-my-opencode-slim

`oh-my-opencode-slim` (v3.0.10) installed via `bunx oh-my-opencode-slim@3.0.10 install --no-tui`. The slim installer owns the `plugins` entry in `opencode.json` (the repo template carries no plugin pin). Provides:

- **2 presets** — control routing (proxy vs direct) and model selection
- **8 agents** — orchestrator, oracle, council, librarian, explorer, designer, fixer, observer (explorer carries the plugin-default MCPs `context7` + `gh_grep` — docs and GitHub search)
- **Council** — 3 councillors running in parallel for consensus decisions
- **Model chains** — the plugin supports primary + fallback chains per agent, but our config uses single-model assignments with client-side fallback disabled (`fallback.enabled: false`); agents always run on their configured model
- **Image analysis** — pasting a screenshot auto-routes it to the observer agent for visual analysis (see Image Analysis Workflow below)
- **Websearch** — zero-key search via tinyfish (`websearch: {provider: "tinyfish"}` in `opencode.json`), allowed by the ordered `permissions` array entry `{action: "websearch", resource: "*", effect: "allow"}`. A paid provider (exa/tavily/firecrawl/parallel) can be added later via its env var.
- **Background orchestration** — native in opencode v2 (background subagents, job board, wake scheduler). No environment variable is needed; the old background-subagents export is gone (03a strips the two legacy opencode env exports from `~/.bashrc`). Slim's `backgroundJobs` block is omitted from the config: its only valid key is `mode`, and the default `"native"` has OpenCode own the child Job lifecycle while Slim adds the `task_status` / `task_cancel` / `task_reply` / `task_report` tools (plus per-session preset routing). The old managed-lifecycle keys (`maxSessionsPerAgent`, timeouts, wake policies) are retired and schema-invalid — the host's native lifecycle replaced them.

### Presets

| Preset | Route | Models |
|--------|-------|--------|
| **LiteLLM-Default** (default) | Proxy → MaaS | glm-5.3 orchestrator/oracle + deepseek-v4.1-flash-1214 all other agents |
| **Huawei-MaaS-Default** | Direct → MaaS | same agent-model mapping, direct to MaaS |

### Agent → Model Mapping

Single-model assignments — no fallback chains (client-side fallback
disabled). `(variant)` = reasoning effort. Model names omit the provider
prefix (preset name indicates LiteLLM proxy vs direct MaaS).

| Agent | LiteLLM-Default | MaaS-Default |
|-------|-----------------|--------------|
| orchestrator | `glm-5.3` (high) | `glm-5.3` (high) |
| oracle | `glm-5.3` (high) | `glm-5.3` (high) |
| council | `deepseek-v4.1-flash-1214` (high) | `deepseek-v4.1-flash-1214` (high) |
| librarian | `deepseek-v4.1-flash-1214` (low) | `deepseek-v4.1-flash-1214` (low) |
| explorer | `deepseek-v4.1-flash-1214` (low) | `deepseek-v4.1-flash-1214` (low) |
| designer | `deepseek-v4.1-flash-1214` (low) | `deepseek-v4.1-flash-1214` (low) |
| fixer | `deepseek-v4.1-flash-1214` (high) | `deepseek-v4.1-flash-1214` (high) |
| observer | `deepseek-v4.1-flash-1214` (low) | `deepseek-v4.1-flash-1214` (low) |

Council Mode seats (3-councillor consensus): alpha = glm-5.3, beta =
glm-5.3, gamma = deepseek-v4.1-flash-1214 (all `high`).

> **Note:** glm-5.3 always thinks (cannot disable); `low` = lightweight,
> `high` = enhanced, `max` = deep (the official mapping).
> deepseek-v4.1-flash-1214 thinking mode is configurable
> (96K max reasoning length); its variant mapping is unverified and may
> be silently ignored.

> **Note:** Client-side fallback is disabled (`fallback.enabled: false`).
> The plugin's fallback was sticky: once a session switched models it never
> returned to its primary, and it often landed on an equally rate-limited
> model. With fallback disabled, agents always run on their primary model.
> The upstream enforces the per-account-per-model pool (verified
> empirically — see `docs/review/archive/stage-1/1a-deployments.md`): over-pool
> traffic gets a clean HTTP 429 after the router's 2 retries, and the lone
> deployment is never benched for 429s (LiteLLM's lone-deployment
> protection), so opencode re-attempts with growing backoff against a
> serving deployment rather than a cooldown outage.

> **Note:** The observer agent is single-model by design: a blind glm
> fallback would hallucinate confident-looking "observations", so observer
> fails fast instead. LiteLLM still provides key-level resilience via 2N
> deployments per model.

### Image Analysis Workflow

Paste a screenshot into the chat and the plugin routes it to the observer
agent automatically:

1. The plugin intercepts the image bytes, saves them to disk, and strips
   them from the orchestrator message — raw image bytes stay out of the
   main context window.
2. The plugin nudges delegation to @observer.
3. Observer (deepseek-v4.1-flash-1214) interprets the image — screenshots,
   diagrams, photos — OCR-extracts exact text, and returns structured
   observations to the orchestrator.

`image_routing` is set to `"auto"` explicitly (the same behavior the key
auto-resolves to when omitted with observer enabled). If all
deepseek-v4.1-flash-1214 deployments fail, vision is lost — observer
fails fast rather than falling back to a blind glm model (by design).
Zero cost in text-only sessions: nothing runs unless an image is pasted.

The interception covers pasted inline-byte images (PNG/JPEG/GIF/WebP)
only — uri-referenced files, PDFs, and tool-produced media stay inline
(a pasted PDF into a glm session still 400s; paste images, not PDFs).

Modalities are load-bearing on **both** models. Image input is declared
to opencode via `"modalities": { "input": ["text", "image"] }` on the
deepseek-v4.1-flash-1214 model entries in `opencode.json` (both provider
blocks) — the `attachment` field does not work for this; opencode's read
tool checks `capabilities.input.image`, populated only from
`modalities.input`, and without it the read tool refuses images and the
observer degrades to external OCR. Conversely, glm-5.3 declares
`"modalities": { "input": ["text"], "output": ["text"] }` on both
provider blocks: opencode defaults modality-undeclared models to
`capabilities.input: ["text", "image"]`, which would report glm as
vision-capable and keep pasted images inline (→ the upstream 400 this
workflow exists to avoid). **Any future non-vision model must declare
text-only modalities the same way** (see the models.sh catalog note).

### Council

3 councillors run in parallel — two on glm-5.3, one on deepseek-v4.1-flash-1214 — each with a different focus:

| Councillor | Model | Focus |
|------------|-------|-------|
| **alpha** | glm-5.3 | Deep reasoning, logical correctness, subtle bugs/edge cases |
| **beta** | glm-5.3 | Architecture, maintainability, trade-offs, long-term implications |
| **gamma** | deepseek-v4.1-flash-1214 | Practical implementation, cost-efficiency, verification steps |

> **Note:** Council report labels in the orchestrator's output may show
> hardcoded example model names (e.g. `gpt-5.6-luna`, `gemini-3-pro`) from
> the plugin's Council Mode prompt template. These are display labels only —
> the councillors actually run with their configured models (alpha/beta:
> glm-5.3, gamma: deepseek-v4.1-flash-1214). Verify
> actual models via LiteLLM logs or the Grafana dashboard.

### Prerequisites

- `curl` — downloads the opencode v2 binary (floor 2.6.0)
- `bun` — for `bunx oh-my-opencode-slim install`
- `jq` — for config parsing

---

## Codex CLI

**Connection:** Codex CLI → `/v1/responses` → `huawei_maas/` provider (bridged to Chat Completions by LiteLLM) → `/openai/v1/chat/completions`

Codex CLI connects to LiteLLM via the OpenAI Responses API. LiteLLM bridges
this to Chat Completions using `use_chat_completions_api: true`, then forwards
to Huawei MaaS's OpenAI endpoint.

### Config Files

| File | Purpose |
|------|---------|
| `~/.codex/config.toml` | Model provider config, default model, subagent policy, MCP servers (`[mcp_servers.*]`) when installed via 04_skills_mcps.sh |
| `~/.codex/model_catalog.json` | Model metadata (context window, input modalities, reasoning levels — the codex `ModelInfo` schema) |
| `~/.codex/.env` | API key (`LITELLM_CODEX_API_KEY=sk-...`), auto-loaded by Codex CLI |

### Custom Provider

Codex CLI uses a custom `litellm_proxy` model provider instead of the
built-in `openai` provider:

```toml
[model_providers.litellm_proxy]
name = "LiteLLM Proxy"
base_url = "http://127.0.0.1:4000/v1"
env_key = "LITELLM_CODEX_API_KEY"
wire_api = "responses"
```

Why a custom provider:
- Codex CLI rejects overriding the reserved `openai` provider name.
- `wire_api = "responses"` (HTTP SSE) is the only supported value in
  current codex; the historical WebSocket-transport rationale from the
  LiteLLM v1.89.3 era no longer applies — the explicit key is kept for
  clarity.
- The `env_key` field lets Codex CLI read the API key from `~/.codex/.env`
  automatically (via dotenvy), no shell exports needed.
- Updates are locked: `check_for_update_on_startup = false` — codex
  updates only with the whole stack via `update.sh`.

### Subagent Policy

- `[agents] enabled = false` — subagent tools disabled because multi-agent
  mode sends `type: "namespace"` tools that Huawei MaaS rejects (only
  `type: "function"` is accepted). Replaces the deprecated
  `[features].multi_agent = false` key (warned on codex 0.177.4; the
  `[agents]` form is silent on 0.180.0 — re-verified at the 2.6.9 bump).

### Bundles (skills + MCP servers)

Lean install: 03b writes no MCP registrations and no skills — bundles
are per-tool optional, added later via `04_skills_mcps.sh`. Measured
context: REA's 263 tool schemas add ~195k tokens to every codex request
(the provider prompt-cache absorbs the prefix on warm runs; a cold
start pays ~$0.28) — which is why the default is lean.

### Model Selection

Models use base names (e.g., `glm-5.3`). Both models are available. Switch
at runtime with `--model`:

```bash
codex --model deepseek-v4.1-flash-1214  # fast, accepts image input
codex --model glm-5.3              # general purpose (default)
```

### Reasoning Effort

`model_reasoning_effort = "high"` in `config.toml` sets the persistent
default (codex's full value list: none/minimal/low/medium/high/xhigh/max/
ultra; the catalog constrains what the picker offers). Per model:

- **glm-5.3**: supports `low`/`high`/`max` (the catalog's
  `supported_reasoning_levels`; the official MaaS mapping: low =
  lightweight, high = enhanced, max = deep — default max). Verified
  end-to-end: the effort reaches MaaS through the Responses bridge
  and differentiates thinking depth (measured 24–28 low vs 29–37
  high reasoning tokens on the same prompt). The in-session
  `/model` picker offers all three levels.
- **deepseek-v4.1-flash-1214**: no supported levels (effort `none`) —
  MaaS ignores `reasoning_effort` for it (verified empirically: no
  thinking-depth change); its thinking runs at the provider default.

### Image Handling

The catalog's `input_modalities` is load-bearing (the same lesson as the
opencode 3a fix): codex defaults modality-undeclared models to
`[text, image]`, which would inline pasted images into glm requests and
eat the upstream 400. Declared per model:

- **glm-5.3**: `["text"]` — pasted images are referenced by path in the
  message (`<image path="...">`), never inlined; the `view_image` tool is
  gated ("you do not support image inputs"); the model can still analyze
  image files via shell (verified: it decoded a PNG's pixel with python).
- **deepseek-v4.1-flash-1214**: `["text", "image"]` — images are inlined
  and vision works (verified end-to-end).

### Prerequisites

- `npm` — for `npm install -g @openai/codex`
- `jq` — for parsing LiteLLM API responses
- `bubblewrap` (`bwrap`) — Codex CLI requires it for sandboxing

---

## Claude Code CLI

**Connection:** Claude Code → `/v1/messages` → LiteLLM **native `/v1/messages` passthrough** (`custom_openai/` deployment + `model_info.supported_endpoints` opt-in — the Anthropic body is forwarded **unchanged**) → MaaS `/anthropic/v1/messages` (the officially documented Anthropic-compatible endpoint — CN-Hong Kong only; `ap-southeast-1` **is** Huawei's Hong Kong region, so this deployment satisfies the constraint)

Claude Code CLI connects to LiteLLM via the Anthropic Messages API. The
claude-* deployments use the passthrough (not the `anthropic/` SDK
transform, which strips `cache_control`): Claude Code's cache breakpoints
reach MaaS intact, and warm requests bill at the cache-read price
(~5× cheaper than full input on the ~15.7k-token prefix, re-measured
at the project 2.6.10 bump — 98.1% cache-read). MaaS's anthropic
endpoint honors **explicit system-block** prefix caching for prefixes
≥ ~2,048 tokens (no automatic caching; message-block placement not
honored as tested; `cache_creation_input_tokens` never reports writes —
judge by `cache_read_input_tokens`).

### Config Files

| File | Purpose |
|------|---------|
| `~/.claude/settings.json` | Runtime config: env vars, modelOverrides/modelPicker (chmod 600) |
| `~/.claude.json` | IDE integration settings (`autoInstallIdeExtension: false`), MCP servers (`.mcpServers` — when installed via `04_skills_mcps.sh`) |

Claude Code reads `settings.json` automatically on startup — no `source` or
`export` needed. Run with `--bare` flag to skip keychain/OAuth checks:

```bash
claude --bare
```

Or add an alias: `alias claude='claude --bare'`

### Environment Variables

Set in the `env` block of `~/.claude/settings.json`:

| Variable | Value | Purpose |
|----------|-------|---------|
| `ANTHROPIC_BASE_URL` | `http://127.0.0.1:4000` | LiteLLM proxy URL (no `/v1`) |
| `ANTHROPIC_AUTH_TOKEN` | `sk-...` (virtual key) | LiteLLM auth as `Authorization: Bearer` (alias: claude-code) — the prescribed gateway credential |
| `DISABLE_AUTOUPDATER` | `1` | No silent version floats — deliberate updates via `update.sh` / `claude update` |
| `ANTHROPIC_MODEL` | `claude-glm-5.3` | Primary model |
| `ANTHROPIC_DEFAULT_OPUS_MODEL` | `claude-glm-5.3` | `/model opus` → gateway flagship |
| `ANTHROPIC_DEFAULT_SONNET_MODEL` | `claude-glm-5.3` | `/model sonnet` → gateway flagship |
| `ANTHROPIC_DEFAULT_HAIKU_MODEL` | `claude-deepseek-v4.1-flash-1214` | `/model haiku` + background tasks → gateway fast model |
| `CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY` | `1` | `/model` picker lists every `claude-*` model from the proxy's `/v1/models` |
| `CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL` | `1` | Prevent VSCode extension auto-install |

### Model Recognition (modelOverrides + modelPicker)

Claude Code only recognizes model IDs it knows, or IDs that appear as values
in `modelOverrides` — unknown `claude-*` IDs hit the unrecognized-model path
(per-session warnings, version-dependent refusals). `03c` writes:

- `availableModels: ["claude-glm-5.3", "claude-deepseek-v4.1-flash-1214"]`
  — the model allowlist: restricts selection to the gateway models and
  **hides everything else from the `/model` picker** (built-in Anthropic
  models with misleading list prices, bare-name gateway rows that would
  route through the lossy translation path). The `opus`/`sonnet`/`haiku`
  aliases still resolve in-list, so subagents and background tasks work.
- `modelPicker` with `replaceBuiltInOptions: true` — the picker shows only
  the Default row + the two labeled gateway rows (verified in the TUI);
  without it the alias/override and discovered rows clutter the list.
- **Auto mode is disabled in this deployment** (observed after the
  allowlist): the permission-classifier convenience is unavailable —
  manual permission prompts work normally. If ever wanted,
  `CLAUDE_CODE_AUTO_MODE_MODEL` pointing at a gateway model is the
  candidate lever (untested).
- `modelOverrides`: `claude-sonnet-5-5[1m]` → `claude-glm-5.3`,
  `claude-haiku-4-5[1m]` → `claude-deepseek-v4.1-flash-1214`. The `[1m]`
  anchors match the models' real 1M-token context windows; requests always
  carry the gateway's IDs (the anchors only feed Claude Code's client-side
  metadata). Requires Claude Code v2.1.200+.
- `modelPicker`: labeled rows ("GLM 5.3 (LiteLLM)", "DeepSeek Flash
  (LiteLLM)") with `behavesAs` anchors, so `/model` offers the gateway models
  under their own names. Re-runs preserve user-added rows.

### VSCode Extension Disabled

Claude Code auto-installs its VSCode extension when run from a VS Code terminal.
The installer prevents this two ways:

1. **`~/.claude.json`** — sets `autoInstallIdeExtension: false` (controls IDE integration)
2. **`CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL=1`** in settings.json env block (runtime override)

The installer also uninstalls the extension if already present (`code --uninstall-extension anthropic.claude-code`).

### Why `claude-` Prefix

LiteLLM routes requests by `model_name`, not by request format. If OpenAI
and Anthropic deployments share the same `model_name` (e.g., `glm-5.3`),
a `/v1/messages` request might randomly hit the OpenAI deployment, triggering
a broken Anthropic→OpenAI→Anthropic translation that drops content. The
`claude-` prefix (e.g., `claude-glm-5.3`) ensures `/v1/messages` always
routes to the Anthropic deployment directly.

### Model Selection

Models use `claude-` prefixed names (e.g., `claude-glm-5.3`) for the
Anthropic endpoint. Both models are available. Switch at runtime with
`--model`:

```bash
claude --bare --model claude-deepseek-v4.1-flash-1214  # fast, accepts image input
claude --bare --model claude-glm-5.3              # general purpose (default)
```

### Prerequisites

- `npm` — for `npm install -g @anthropic-ai/claude-code`
- `jq` — for parsing LiteLLM API responses and writing settings.json

---

## Pi Agent

**Connection:** Pi → `/v1/chat/completions` → `huawei_maas/` provider → `/openai/v1/chat/completions`

Pi agent connects to LiteLLM via the OpenAI Chat Completions API. LiteLLM
forwards to Huawei MaaS using the `huawei_maas/` provider prefix.

### Config Files

| File | Purpose |
|------|---------|
| `~/.pi/agent/models.json` | Provider config: LiteLLM baseUrl, apiKey, model list (chmod 600) |
| `~/.pi/agent/mcp.json` | MCP servers (`.mcpServers` — when installed via `04_skills_mcps.sh` and REA setup) |

### Model Selection

Pi reads `models.json` on startup. The `providers.LiteLLM` block defines:
- `baseUrl`: `http://127.0.0.1:4000/v1`
- `api`: `openai-completions`
- `apiKey`: virtual key (minted by `03d_pi.sh`, alias "pi")
- `models[]`: all models from `models.sh` with `contextWindow`,
  `maxTokens`, and the capability declarations (the 3d review):
  - `input`: the modality list — `["text", "image"]` for
    `VISION_MODELS` (deepseek), `["text"]` otherwise (glm). Without
    the declaration pi defaults every model to text-only, silently
    placeholder-pasting images in vision sessions.
  - `reasoning`: `true` for `REASONING_MODELS` (both) — enables
    pi's thinking control (`/thinking` levels, the
    `--model id:level` suffix).

### Thinking Levels

Pi's `/thinking` control offers off/minimal/low/medium/high/xhigh/max,
clamped per model. **MaaS accepts only `low`/`high`/`max` for glm** —
pi's default `medium` 400s ("reasoning_effort must be [low, high,
max]"), so `03d` writes `defaultThinkingLevel: "high"` into
`settings.json` (with `defaultModel: "glm-5.3"`). **`high` = enhanced
— a deliberate, documented deviation from MaaS's `max` (deep)
default**: deeper thinking spends more reasoning tokens, so the
stack standardizes on enhanced across codex and pi (deepseek
ignores the effort field). No compat knobs are set — the pi docs
warn against enabling them speculatively.

### Image Handling

The best of the four tools: pasted/read images in **deepseek** sessions
are sent inline (vision works, declared via `input`); in **glm**
sessions the image is replaced with a placeholder per request (no
upstream 400, TUI-only warning) — and the agentic model can still
analyze the file via its bash tool (verified: glm decoded a PNG's
dominant colors with PIL).

### Prerequisites

- Updates are locked: pi is manual-only (`pi update`) — components
  update only with the whole stack via `update.sh`.
- `node` ≥22.23.4 + `npm` — the primary install path (`npm install -g
  @earendil-works/pi-coding-agent`; NodeSource-installed when missing)
- `curl` — LiteLLM health check and the fallback pi.dev installer download
- `jq` — for generating models.json from the model catalog

---

## Repair

| Symptom | Fix |
|---------|-----|
| LiteLLM won't start | `docker compose logs litellm --tail 50` |
| `litellm` keeps restarting | Check `docker compose logs db`, verify `DB_PASSWORD` |
| `password authentication failed for user "llmproxy"` | `DB_PASSWORD` in `.env` no longer matches the postgres volume (it keeps its first-init password). No-data-loss fix — align the database with the current `.env` value: `docker exec litellm_pg_db psql -U llmproxy -d litellm -c "ALTER USER llmproxy WITH PASSWORD '<DB_PASSWORD from .env>';"` (works without the old password — the container's unix-socket auth is trusted). Alternatives: restore `DB_PASSWORD` from the `.env` used when the volume was created, or re-initialize: `docker compose down && docker volume rm litellm_postgres_data` (loses virtual keys and usage history). `02_litellm.sh` detects this and prints these steps |
| 401 Unauthorized | Key must start with `sk-` |
| 404 model not found | Model name case-sensitive |
| MaaS 403 | Verify key at https://console.huaweicloud.com/modelarts/ — region must be `ap-southeast-1` |
| `unhealthy_count > 0` | Check MaaS key/model/region — may be transient |
| Virtual key 403 | Check with `/key/info` — may be expired |
| Port conflict | `ss -tlnp \| grep -E ':(4000\|5432\|9090\|3000) '` |
| Validation fails | `./scripts/05_validate.sh` — see Recovery table in [SKILL.md](./SKILL.md) |
| Prometheus not scraping | Check `docker compose logs prometheus --tail 20`; verify `litellm:4000` reachable from Prometheus container |
| Grafana dashboard blank | Check datasource UID: `curl http://127.0.0.1:3000/api/datasources/name/Prometheus \| jq .uid` — must be `prometheus` |
| Grafana not loading | `docker compose restart grafana` |
| Grafana dashboard stale after upgrade | `docker compose restart grafana` — hard restart picks up provisioning changes |
| Claude Code `claude not found` | `npm install -g @anthropic-ai/claude-code` |
| Claude Code 401 | Check `ANTHROPIC_AUTH_TOKEN` in `~/.claude/settings.json` env block — must start with `sk-` |
| Claude Code model rejected | Model name case-sensitive — use `claude-` prefixed names (e.g., `claude-glm-5.3`) |
| opencode config invalid or wrong shape (v1-era flat MCP block, `permission` object, `agent.*.disable`) | Re-run `./scripts/03a_opencode.sh` — rewrites the v2 config and migrates legacy MCP entries |
| `opencode < 2.6.0` (validation floor failure) | Re-run `./scripts/03a_opencode.sh` — upgrades the binary in place |

### Lifecycle

| Action | Command |
|--------|---------|
| Graceful stop | `docker compose down` (preserves data volumes) |
| Start | `docker compose up -d` |
| Restart one service | `docker compose restart <service>` |
| Restart all | `docker compose restart` |
| View logs | `docker compose logs <service> --tail 50 -f` |
| Full reset | Dump first if you need the data (see below), then `docker compose down -v; rm -f .env` (destroys all data) |

### Database dump & restore (manual)

The PostgreSQL database holds spend history, virtual keys, and budgets —
but it is reproducible state: virtual keys re-mint via a 03x re-run,
spend history is bounded to 30 days by LiteLLM's retention job, and the
admin account re-creates via `/user/update`. The backup script was
removed for leanness (2026-12-18); dump manually only when you need to
preserve data across a `docker compose down -v`:

```bash
docker compose exec -T db pg_dump --clean --if-exists -U llmproxy litellm > dump.sql
# restore into a wiped volume (wait for the db to accept connections —
# `up -d db` returns at "running", not "healthy"; re-run the psql line
# if it hits connection-refused):
docker compose down && docker volume rm litellm_postgres_data && docker compose up -d db
sleep 10
docker compose exec -T db psql -U llmproxy -v ON_ERROR_STOP=1 litellm < dump.sql
docker compose up -d   # bring the rest of the stack back
```

Dumps contain spend history and key hashes — keep them owner-only
(chmod 600) and never commit them.

### Key Rotation (`--force`)

Rotating immutable secrets invalidates all virtual keys — the tools will need
re-configuration after rotation.

```bash
# 1. Regenerate all secrets (master key, salt, Grafana password;
#    DB_PASSWORD is kept when the postgres volume exists — see below)
./scripts/01_env.sh --force

# 2. Regenerate LiteLLM config with new master key
./scripts/02_litellm.sh

# 3. Re-mint virtual keys for each installed tool
./scripts/03a_opencode.sh    # mints new key, updates opencode.json
./scripts/03b_codex.sh       # mints new key, updates config.toml
./scripts/03c_claude_code.sh # mints new key, updates settings.json
./scripts/03d_pi.sh          # mints new key, updates models.json

# 4. Verify
./scripts/05_validate.sh
```

Restart any running opencode session after rotation (exit with `/exit` or
Ctrl+C, start fresh): a running session's subagent spawns carry the key
captured at session start.

**What changes:**
- `LITELLM_MASTER_KEY` — new value, all old virtual keys stop working
- `LITELLM_SALT_KEY` — new value, LiteLLM internal encryption rotated
- `DB_PASSWORD` — kept when the postgres volume `litellm_postgres_data`
  exists (a rotated value could never authenticate against it; to rotate
  it, remove the volume first — `docker compose down && docker volume rm
  litellm_postgres_data` — which loses virtual keys and usage history)
- `GRAFANA_ADMIN_PASSWORD` — new value, Grafana login changes

**What's preserved:**
- `HUAWEI_MAAS_API_KEY` and all extra keys
- `PROMETHEUS_RETENTION`, `BIND_ADDRESS`, endpoint URLs
- All Docker volumes (PostgreSQL data, Prometheus data, Grafana data)

---

## Uninstall

`scripts/uninstall.sh` removes all or part of the installation.

| Artifact | Path | Removed by |
|----------|------|------------|
| opencode config | `~/.config/opencode/opencode.json` | `--tool=opencode` |
| slim plugin config | `~/.config/opencode/oh-my-opencode-slim.json` | `--tool=opencode` |
| opencode CLI/service state | `~/.config/opencode/cli.json`, `~/.config/opencode/service.json` | `--tool=opencode` |
| opencode v2 runtime dirs | `~/.cache/opencode`, `~/.local/share/opencode` (session data — prompted, kept by default), `~/.local/state/opencode` | `--tool=opencode` |
| codex config | `~/.codex/config.toml` | `--tool=codex` |
| codex model catalog | `~/.codex/model_catalog.json` | `--tool=codex` |
| codex env | `~/.codex/.env` | `--tool=codex` |
| claude settings | `~/.claude/settings.json` | `--tool=claude` |
| claude global config | `~/.claude.json` | `--tool=claude` |
| pi config | `~/.pi/agent/models.json` | `--tool=pi` |
| agent skill dirs | `~/.config/opencode/skills/`, `~/.codex/skills/`, `~/.pi/agent/skills/`, `~/.claude/skills/` | `--tool=<t>` (companion + drawio skills; REA skill — claude's personal dir at `--tool=claude`, shared `~/.agents` dir only at `--tool=all`/`--all`) |
| REA/drawio MCP registrations | per-tool configs | `--tool=<t>` |
| shared REA skill dir | `~/.agents/skills/reverse-engineer-anything` | `--tool=all` / `--all` (with global cleanup; `--bundles --tool=all` also covers it) |
| pi MCP config | `~/.pi/agent/mcp.json` | `--tool=pi` (deleted when empty after unregistration) |
| Docker containers + volumes + images | — | `--docker` |
| Repository (`.env`, configs, scripts) | `$PROJECT_DIR` | `--repo` |

Binaries, configs, `.bashrc` entries, and backup files (`*.bak.*`) are
removed; runtimes (bun, pi-node) are removed only after confirmation. Global
`rea`/npm packages and the shared `~/.agents` skill dir are removed only when
all agents are removed; NodeSource Node is left installed. The `.env`
virtual-key records are **preserved** on tool uninstall — the LiteLLM keys
survive in the DB (only `--docker`/`--all` destroy them), so a reinstall
reuses the same key via the 03x scripts' .env-first chain. Full flag reference
and examples: see [INSTALLATION.md § Uninstall](./INSTALLATION.md#uninstall).
Bundle-only removal (`--bundles --tool=<t|all>`) is covered in the
[Agent Tool Bundles](#agent-tool-bundles) lifecycle section.

---

## Remote Access

All ports bind to `127.0.0.1` by default (localhost only). To access from
another machine (e.g. your laptop when the stack runs on a VM):

### Option A — SSH Port Forwarding (recommended)

No config change needed. Forward remote ports to your local machine:

```bash
ssh -L 4000:127.0.0.1:4000 \
    -L 3000:127.0.0.1:3000 \
    -L 9090:127.0.0.1:9090 \
    user@vm-host
```

| Local URL | Service |
|-----------|---------|
| `http://localhost:4000/ui` | LiteLLM Admin UI |
| `http://localhost:4000/v1/chat/completions` | LiteLLM proxy API |
| `http://localhost:3000` | Grafana dashboard |
| `http://localhost:9090` | Prometheus |

Traffic is encrypted via SSH. No ports exposed to the network.

### Option B — Bind to All Interfaces

Set `BIND_ADDRESS` in `.env` to expose ports to all network interfaces:

```bash
# In .env:
BIND_ADDRESS="0.0.0.0"

# Apply:
docker compose up -d
```

Then access via the VM's IP address:

| URL | Service |
|-----|---------|
| `http://<vm-ip>:4000/ui` | LiteLLM Admin UI |
| `http://<vm-ip>:3000` | Grafana dashboard |
| `http://<vm-ip>:9090` | Prometheus |

**Security:** Ensure firewall rules limit access to trusted IPs only:

```bash
# Example: ufw (Ubuntu)
ufw allow from <your-laptop-ip> to any port 4000
ufw allow from <your-laptop-ip> to any port 3000
ufw allow from <your-laptop-ip> to any port 9090
```
