# Installation

Complete reference for the installation process: the pipeline, what every
script does, ordering, flags, environment variables, prerequisites, the
loose-coupling contract, recovery, and upgrade procedure.

For a human-friendly overview, see [README.md](./README.md). For the
agent-facing install procedure, see [SKILL.md](./SKILL.md). For architecture
and config reference, see [REFERENCE.md](./REFERENCE.md).

---

## Quick Start

```bash
curl -fsSL https://raw.githubusercontent.com/wallacelw/oh-my-coding-maas-gateway/main/scripts/bootstrap.sh | bash
```

That's it. Bootstrap clones itself into `/home/oh-my-coding-maas-gateway`
(or a directory you choose), shows a colored menu to select what to install,
and collects your Huawei MaaS API key (validated against the MaaS endpoint;
or pass `--api-key=` / the `HUAWEI_MAAS_API_KEY` env var). Bootstrap's own
menus are the only interactive part — every step it dispatches then runs
non-interactive: prerequisites install automatically, secrets
auto-generate, and the agent bundles are an explicit prompt in the scope
menu (default yes; non-interactive runs install them unless opted out
with `--no-skill` / `--no-bundles`).

**Prefer to clone first?** Equivalent:

```bash
git clone https://github.com/wallacelw/oh-my-coding-maas-gateway /home/oh-my-coding-maas-gateway
cd /home/oh-my-coding-maas-gateway
./scripts/bootstrap.sh
```

---

## Pipeline

Bootstrap is a thin sequencer. It resolves the tool selection, ensures core
prerequisites, then runs the numbered steps in order. Each step owns one
domain and is independently runnable.

| Order | Script | Domain |
|-------|--------|--------|
| — | `bootstrap.sh` | Orchestration |
| 01 | `01_env.sh` | Environment & secrets |
| 02 | `02_litellm.sh` | LiteLLM proxy + observability |
| 03a | `03a_opencode.sh` | opencode |
| 03b | `03b_codex.sh` | Codex CLI |
| 03c | `03c_claude_code.sh` | Claude Code CLI |
| 03d | `03d_pi.sh` | Pi agent |
| 04 | `04_skills_mcps.sh` | Skills & MCP bundles |
| 05 | `05_validate.sh` | Validation |

Full per-script reference — purpose, optionality, and behavior — lives in
[REFERENCE.md § Scripts](./REFERENCE.md#scripts).

### Ordering

`01 env` (everything needs `.env`) → `02 litellm` (tools need the proxy live)
→ `03a/03b/03c/03d` tools (independent, optional, any relative order) →
`04 skills & MCP bundles` (companion skill + optional REA/drawio bundles into
installed agents) → `05 validate` (last, checks everything including bundles).

Maintenance scripts (`update.sh`, `uninstall.sh`, `install-skill.sh`) run
manually; they are never part of the install sequence.

### Helpers (`scripts/helpers/`)

Shared libraries sourced by the pipeline steps. Not run directly.

| File | Used by | Provides |
|------|---------|----------|
| `prereqs.sh` | bootstrap, 01–05 | `prereq_ensure_apt`, `prereq_ensure_bun`, `prereq_ensure_npm`, `prereq_ensure_docker`, `prereq_ensure_node_mcp` (soft-fail Node ≥22.23.4 via NodeSource for MCP bundles — pi-managed Node trees are excluded so bundles never install into pi's versioned dirs), `npm_install_global` (writable-prefix-or-sudo npm install, shared by 03b/03c/03d/04). Each install runs under a spinner (`  Installing curl... done`). |
| `keys.sh` | bootstrap, 01–03d | `resolve_master_key` (env → `.env` → prompt), `mint_or_reuse_key` (alias lookup + mint), `update_env_var` (replace-or-append a var in `.env` — used by 03a–03d to record the virtual keys, the credential record), `validate_maas_key` (0=valid / 1=rejected / 2=endpoint unreachable; used by bootstrap's key prompt and 01_env). |
| `common.sh` | all scripts | `is_interactive`, `source_env`, `retry_curl`, `strip_jsonc`, `mask_key`, `file_perms`, `backup_with_prune`, logging (`log_step`, `log_desc`, `log_done`, `log_ok`, `log_info`, `log_warn`, `log_error`, `log_dim`), prompts (`prompt_yesno`, `prompt_input`, `prompt_password`), `run_filtered` (subprocess output filtering), `run_with_spinner` (long operations). |
| `models.sh` | 02, 03d, 05, bootstrap | `MODELS` array + `MODEL_COUNT` + `OFF_PEAK_PRICING` array + `REASONING_MODELS` array + `VISION_MODELS` array — model catalog and time-based differential pricing sourced by bootstrap.sh, 02_litellm.sh, 03d_pi.sh, and 05_validate.sh. To add/remove a model: edit `models.sh` (the LiteLLM `config.yaml` is emitted inline from this catalog) plus `opencode.json.template` and `model_catalog.json`. Add to `REASONING_MODELS` if the model surfaces reasoning (`reasoning_effort` pass-through or thinking mode); add to `OFF_PEAK_PRICING` if it has off-peak pricing; add to `VISION_MODELS` if it accepts image input (set `modalities` to include `image` in `input` on its `opencode.json.template` entries). Update `configs/opencode/oh-my-opencode-slim.json.template` only if agents should use the new model. |
| `skills.sh` | 04, 05, uninstall | Companion skill install/uninstall helpers for each agent tool (opencode, codex, pi, claude) + directory-based bundle install with per-file drift detection. |
| `mcp.sh` | 04, 05, uninstall | Merge-safe MCP server registration per tool (opencode `.mcp.servers`, codex `[mcp_servers.*]` sentinel blocks, claude/pi `.mcpServers`); register/unregister/verify; backup-before-write, compare-before-write. |
| `versions.sh` | bootstrap, 02, 03a, 03d, 04, 05, update | The versions manifest — every pin with no native home: `SLIM_VERSION` (the slim plugin pin), `OPENCODE_MIN_VERSION` (the opencode floor), bundle pins (`REA_AGENTS_VERSION`, `DRAWIO_MCP_VERSION`, `NODE_MCP_MIN_VERSION`). Docker image tags stay compose-native in `docker-compose.yml` (`compose_image_tag` parses them). `show_installed_versions` — component version table for the install summary; shared `slim_version()` / `compose_image_tag()` getters. |

---

## Per-script details

### `bootstrap.sh`

The only script a human runs. Prompts for an install directory (default:
current parent, or `/home` if standalone). If running standalone (no repo
detected), clones the repo to the target location and re-execs. Parses
`--tool=`, `--virtual-key=`, `--api-key=`, `-y`/`--yes`, `--no-skill`,
`--no-bundles`, and `--dry-run`. Ensures core prerequisites (git,
python3, curl, jq). Shows a colored tool-selection menu if `--tool=` is not
given. In interactive menu mode, prints a prerequisite→tools mapping for customer validation. Dispatches
steps 01–05. Prints a colored summary with service URLs, config file paths,
masked virtual keys, a dim key-rotation tip, and advice to restart the shell.

**Non-interactive pipeline:** every dispatched step runs with
`AUTO_YES=true` (via bootstrap's `run_step` helper) — bootstrap's own menus
above are the single interactive surface. Prerequisite installs
auto-accept, secrets auto-generate, 03x skip optional prompts, and 04
installs the default bundles without its menu. Standalone runs of the step
scripts keep their interactive prompts.

**MaaS API key:** collected before any pipeline step runs — precedence
`--api-key=` / env var > existing `.env` value > validated interactive
prompt (rejects placeholders; re-prompts on API rejection). Headless runs
without any key fail fast with an actionable error.

**Exit codes:** 0 = complete; 1 = validation or skill-install failure
(validation rc wins); 3 = agent-bundle issues (REA/drawio) without
`--strict` — the summary line says which.

### `01_env.sh`

Owns `.env` — the stack's single credential record (every login and
secret for every component, one organized file). For each secret
(`LITELLM_MASTER_KEY`, `LITELLM_SALT_KEY`, `DB_PASSWORD`,
`GRAFANA_ADMIN_PASSWORD`, `PROMETHEUS_RETENTION`), prompts to
use an auto-generated value or enter a custom one (non-interactive —
including every bootstrap-dispatched run — defaults to auto-generated; the
custom-value prompts appear only in standalone interactive runs). On re-run,
preserves existing secrets (idempotent). The coding-tool virtual keys
(`OPENCODE/CODEX/CLAUDE_CODE/PI_VIRTUAL_KEY`) are minted by the 03x
scripts and recorded here; 01 preserves them and never generates them.
Collects the Huawei MaaS API key
from the `HUAWEI_MAAS_API_KEY` environment variable, an existing `.env`
value, or an interactive prompt (bootstrap collects it earlier — see the
`bootstrap.sh` section). Single MaaS key: the upstream rate-limit pool is
per account per model, so extra keys do not multiply quota; legacy
multi-key vars in an existing `.env` are dropped on rewrite.
Configures git hooks to block committing secrets. `--force` regenerates all
secrets (for key rotation) — except `DB_PASSWORD`, which is kept when the
postgres volume `litellm_postgres_data` exists (the volume keeps its
first-init password; a rotated one could never authenticate).

### `02_litellm.sh`

Generates `configs/litellm/config.yaml` from `.env` and the `models.sh` catalog (emitted inline) — one deployment per model
per format (dual OpenAI + Anthropic), 2 per model, 4 total. Checks ports 4000/5432/9090/
3000 are free. Logs the image versions being deployed, then runs
`docker compose up -d` (LiteLLM + PostgreSQL + Prometheus + Grafana).
Waits up to 180s for LiteLLM to become healthy (big-version upgrades run
prisma migrations on the existing volume). Fails fast with the container's
log tail and recovery steps when it detects a DB auth failure
(`DB_PASSWORD` no longer matches the volume's first-init password) or a
crash-looping container — instead of burning the whole budget. Skips the
config-reload restart when `up -d` already recreated the container. Supports
`--routing-strategy=` and `--dry-run` (renders the would-be config to a
temp file, prints a diff summary against the current config, writes
nothing, and skips prereq installs and MaaS key validation).

### `03a_opencode.sh`

Installs the opencode v2 binary from https://opencode.ai/v2/install (via curl,
output filtered with `run_filtered`; floor `OPENCODE_MIN_VERSION` 2.6.0, derived
from slim's `engines.opencode` — an older installed binary is upgraded in place),
the oh-my-opencode-slim plugin (v3.0.10, via `bunx oh-my-opencode-slim@3.0.10
install --no-tui` — 2 presets, 8 agents; the installer owns the `plugins` entry
in `opencode.json`, and the repo template carries no plugin pin), mints a virtual
key (alias "opencode"), and writes `~/.config/opencode/opencode.json` (v2 shape:
`agents.<id>.disabled`, an ordered `permissions` array, `websearch.provider:
"tinyfish"`, and MCP servers under `mcp.servers`) + `oh-my-opencode-slim.json`.
Supports `--virtual-key=` and `--dry-run`. It also strips the two legacy opencode
env exports (built-in websearch and background subagents) from `~/.bashrc` —
both are gone in v2 (tinyfish is the zero-key websearch default; background
subagents are native).

### `03b_codex.sh`

Installs the OpenAI Codex CLI (via npm), mints a virtual key (alias "codex"),
and writes `~/.codex/config.toml` (custom `litellm_proxy` provider,
`wire_api=responses`), `model_catalog.json`, and `.env` with the API key.
Supports `--virtual-key=` and `--dry-run`.

### `03c_claude_code.sh`

Installs the Claude Code CLI (via npm), mints a virtual key (alias
"claude-code"), writes `~/.claude/settings.json` (env block pointing to the
LiteLLM proxy via the Anthropic Messages API), and disables the VSCode
extension auto-install. Supports `--virtual-key=` and `--dry-run`.

The settings block also makes Claude Code **recognize** the gateway's
`claude-*` model IDs: Claude Code only recognizes IDs it knows or that appear
as `modelOverrides` values — unknown `claude-*` IDs hit the
unrecognized-model path (per-session warnings, version-dependent refusals).
`03c` anchors each gateway ID to a `[1m]`-suffixed known Anthropic ID
(`claude-sonnet-5-5[1m]` → `claude-glm-5.3`,
`claude-haiku-4-5[1m]` → `claude-deepseek-v4.1-flash-1017`), adds
`modelPicker` rows so `/model` lists the gateway models under their own
labels, repoints the `opus`/`sonnet`/`haiku` aliases at the gateway models
via `ANTHROPIC_DEFAULT_*_MODEL`, authenticates with
`ANTHROPIC_AUTH_TOKEN` (Bearer — the prescribed gateway credential),
pins updates off (`DISABLE_AUTOUPDATER=1` — deliberate updates only),
and enables gateway model discovery.
Requests always carry the gateway's model IDs; the Anthropic anchors only
feed Claude Code's client-side metadata (context window, capability
defaults). Re-runs merge-preserve user-added env vars, `modelOverrides`
entries, and `modelPicker` rows. Requires Claude Code v2.1.200+ for the
override resolution; older versions still work but keep the unrecognized-model
warnings.

### `03d_pi.sh`

Installs the Pi coding agent — via `npm install -g
@earendil-works/pi-coding-agent` (the primary path in every mode, with
Node ≥ 22.23.4 ensured first via NodeSource when missing), falling back to
the pi.dev installer only when npm-direct fails (or npm is missing) or
Node was declined interactively. The fallback is run so pi can never auto-start: the upstream
installer's "Start pi now? [Y/n]" prompt self-disables when its stdout is
not a tty (interactive runs pipe through `tee /dev/tty`; headless runs use
`setsid` with no controlling terminal). Never launches pi. Mints a virtual
key (alias "pi"), and writes `~/.pi/agent/models.json` (LiteLLM provider
pointing to the proxy via OpenAI Chat Completions API). Supports
`--virtual-key=` and `--dry-run`.

### `04_skills_mcps.sh`

Installs the **companion skill** plus two optional **agent tool bundles**
into each detected coding agent (opencode, codex, claude, pi) — the
opt-in installer: under the lean-all default no tool carries external
bundles until this script installs them. Standalone
interactive runs show a numbered menu (all bundles pre-selected,
comma combos
allowed, scope summary + confirm); `--yes`/non-interactive runs — including
every bootstrap-dispatched run — install with defaults (opt out via
bootstrap's `--no-skill` / `--no-bundles`).

**`--remove`** is the other half of the bundle lifecycle: per-tool,
per-bundle removal (`--remove --rea --tool=codex`). The interactive
remove menu defaults to `[none]` — removal is opt-in per bundle;
non-interactive runs need explicit `--skill`/`--rea`/`--drawio`.
`--purge` additionally removes the shared npm globals (only when no
tool still registers the bundle). `uninstall.sh --bundles` remains the
whole-stack teardown.

- **Companion skill** — this repo's SKILL.md (gateway operations guidance).
  Failure is a hard error (status quo).
- **REA bundle** — reverse-engineering MCP server + skill
  (`rea-agents`, pinned in `helpers/versions.sh`). Registers via
  `rea setup --yes --client <id>` per installed tool (REA writes its own
  registration with pinned absolute Node + binary paths and installs its
  skill). A rea version change forces re-registration for every tool —
  existing registrations pin the previous binary's path. Missing analysis
  engines (Ghidra/IDA/JADX/Kuna) are warnings only — static
  JS/Electron/.NET analysis works without them.
- **drawio bundle** — diagramming MCP server (`@drawio/mcp`, pinned) +
  vendored skill (`skills/drawio/`). Registered with absolute Node +
  entry-script paths so agent-runtime PATH cannot break it.

Bundles are **soft-fail**: a declined Node or curl/jq install, npm outage, or
per-tool
setup failure logs a warning and continues — the step exits 0 when clean,
1 when the companion skill fails (or any bundle failure under `--strict`),
and **3** for bundle issues without `--strict` (bootstrap surfaces this as
"Bootstrap completed with agent-bundle issues" instead of "complete").
Node ≥22.23.4 is ensured automatically when either bundle runs (NodeSource
22.x; pi's bundled Node is never used — pi-managed Node trees are excluded
from resolution so bundles never install into pi's versioned dirs).
`--refresh-only` refreshes only already-registered bundles — never adds new
ones (used by `update.sh`).

Flags: `--dry-run`, `--no-skill`, `--no-rea`, `--no-drawio`, `--yes`,
`--refresh-only`, `--strict`, `--skip-opencode`, `--skip-codex`,
`--skip-claude-code`, `--skip-pi`, `--remove [--skill] [--rea]
[--drawio] [--tool=LIST] [--purge]`.

Skill locations:
- opencode: `~/.config/opencode/skills/<name>/SKILL.md`
- codex: `~/.codex/skills/<name>/SKILL.md`
- pi: `~/.pi/agent/skills/<name>/SKILL.md`
- claude: `~/.claude/skills/<name>/SKILL.md`

(`<name>` is `oh-my-coding-maas-gateway`, `reverse-engineer-anything`
(installed by REA), or `drawio`.)

### `05_validate.sh`

Validates all installed components in sections A–H:
`.env` completeness, Docker services, LiteLLM health + config, Prometheus +
Grafana, each tool's config + API smoke test, cross-tool key isolation
(section G), and (section H) agent tool
bundles — Node version used by MCP registrations, REA + drawio registrations
per tool, bundle skills, config permissions, TOML parse, and `rea doctor`.
Absent bundles are notes (optional — the lean default); installed-but-broken bundles fail.
Supports `--dry-run`,
`--litellm-only`/`--opencode-only`/`--codex-only`/`--claude-code-only`/`--pi-only`
(scoped), `--skip-opencode`/`--skip-codex`/`--skip-claude-code`/`--skip-pi`
(additive), and `--skip-bundles`.

### `06_backup.sh` (removed)

Removed for leanness (2026-12-18): the database is reproducible state —
virtual keys re-mint in seconds via a 03x re-run, spend history is
already bounded to 30 days by LiteLLM's retention job, and the admin
account re-creates via `/user/update`. To preserve data before a
`docker compose down -v` reset, dump manually:

```bash
docker compose exec -T db pg_dump --clean --if-exists -U llmproxy litellm > dump.sql
# restore (into a wiped volume): docker compose exec -T db psql -v ON_ERROR_STOP=1 litellm < dump.sql
```

---

## Flags

### `bootstrap.sh`

| Flag | Effect |
|------|--------|
| `--tool=VAL` | `all` (default), `litellm`, `opencode`, `codex`, `claude`, `pi`, or comma combo (e.g. `opencode,codex`). Skips the menu. |
| `--virtual-key=sk-...` | Reuse an existing opencode virtual key, skip minting. |
| `--api-key=KEY` | Huawei MaaS API key (alternative to `HUAWEI_MAAS_API_KEY` env var). |
| `-y`, `--yes` | Auto-accept all prompts, install all tools (non-interactive mode). |
| `--dry-run` | Preview without side effects — no installs, no file writes, no key validation, no proxy required. Bootstrap prints each step header with the command it would run (e.g. `Would run: scripts/02_litellm.sh`); the steps themselves are not executed. |
| `--no-skill` | Skip the companion skill only (step 04); agent bundles still offered. |
| `--no-bundles` | Skip the agent tool bundles (REA + drawio); companion skill still offered. |
| `-h`, `--help` | Print usage and exit 0. |

**Dry-run contract:** `--dry-run` is side-effect-free in every script —
prerequisite installs, file writes, key validation, and the LiteLLM
proxy-reachability check are all skipped, so an existing clone can preview a
full install (with no clone yet, the standalone dry-run stops after the
would-clone step). Standalone step runs print what they would do: the 03x
scripts list the installs, config writes, and key mint they would perform;
`02_litellm.sh` prints the would-be config with a diff summary (see its
section above).

### `01_env.sh`

| Flag | Effect |
|------|--------|
| `--force` | Regenerate all immutable secrets (for key rotation). Invalidates existing virtual keys. Keeps `DB_PASSWORD` when the postgres volume exists. |
| `--dry-run` | Preview the write (fresh vs preserved secrets, the MaaS-key source, the VK records) — no `.env` written, no git hooks, no prerequisite installs. |

### `04_skills_mcps.sh`

| Flag | Effect |
|------|--------|
| `--dry-run` | Print the plan (including resolved paths), write nothing. |
| `--yes` | Non-interactive; install all selected bundles with defaults. |
| `--no-skill` | Skip the companion skill only (bundles still offered). |
| `--no-rea` | Skip the REA bundle. |
| `--no-drawio` | Skip the drawio bundle. |
| `--refresh-only` | Refresh only already-registered bundles/skills; never add new ones. |
| `--strict` | Bundle failures exit 1 instead of 3 (default: bundle issues exit 3 — a warning, not a hard failure; see exit codes above). |
| `--skip-<tool>` | Exclude a tool (`--skip-opencode`, `--skip-codex`, `--skip-claude-code`, `--skip-pi`). |
| `--remove` | Removal mode: per-tool, per-bundle removal (the other half of the bundle lifecycle). Needs a selection — `--skill`, `--rea`, `--drawio` — or the interactive remove menu (default `[none]`). |
| `--tool=LIST` | In `--remove` mode: narrow the removal to the listed tools (`--tool=opencode,codex`); default: all detected agents. |
| `--purge` | In `--remove` mode: also remove the npm globals (`rea-agents`, `@drawio/mcp`) — only when no tool still registers the bundle. |

### `05_validate.sh`

| Flag | Effect |
|------|--------|
| `--dry-run` | Structure checks only, no network calls. |
| `--litellm-only` | Only LiteLLM proxy checks. |
| `--opencode-only` | LiteLLM + opencode config checks. |
| `--codex-only` | LiteLLM + Codex CLI config checks. |
| `--claude-code-only` | LiteLLM + Claude Code CLI config checks. |
| `--pi-only` | LiteLLM + Pi agent config checks. |
| `--skip-opencode` | Skip opencode checks (additive). |
| `--skip-codex` | Skip Codex checks (additive). |
| `--skip-claude-code` | Skip Claude Code checks (additive). |
| `--skip-pi` | Skip Pi agent checks (additive). |
| `--skip-bundles` | Skip the agent tool bundles section (H). |

The `--xxx-only` flags are mutually exclusive. The `--skip-*` flags combine
with anything.

---

## Environment Variables

These control the install when set before running `bootstrap.sh`. When
absent, the scripts prompt interactively (or error in non-interactive mode).

The full environment-variable contract — every variable, who sets it, who
reads it, format, and rotation risk — is in
[REFERENCE.md § Key Contract](./REFERENCE.md#key-contract).

All other secrets (`LITELLM_SALT_KEY`, `DB_PASSWORD`, `GRAFANA_ADMIN_PASSWORD`,
`PROMETHEUS_RETENTION`) are auto-generated by `01_env.sh` and stored in `.env`.

---

## Colored Output & Action Labels

All scripts use a shared logging system from `helpers/common.sh`:

- **Colors** auto-enable on TTY, disable on piped/CI output.
- `log_step` — bold green box-drawing section headers (`┌── Title ──┐`)
- `log_desc` — cyan info line before each step
- `log_done` — green dim completion line after each step
- `log_ok` / `log_info` / `log_warn` / `log_error` — green ✓ / blue → / yellow ⚠ / red ✗
- `log_dim` — dim secondary text

Prerequisite installs run under a spinner (`  Installing curl... done`).
Each pipeline script announces itself with a `log_step` header (e.g.
`Step 02 — LiteLLM proxy + observability`), so every line of output is
attributable to its step.

Third-party subprocess output is filtered via `run_filtered` — suppresses
GitHub star prompts, npm warnings, and deprecation notices, showing remaining
lines with a dim `[tag]` prefix.

### Interactive Prompts

- `prompt_yesno "question" [y|n]` — colored `? Question [Y/n]`, auto-defaults on non-TTY
- `prompt_input "question" [default]` — colored input with default hint
- `prompt_password "label" "auto_value" [prefix]` — shows masked auto-generated preview, offers custom entry; when `prefix` is given, custom input is validated and re-prompted on mismatch (e.g. `LITELLM_MASTER_KEY` requires `sk-`)

In standalone interactive runs of `01_env.sh`, each secret prompts: "Use
auto-generated value? [Y/n]" or enter custom. Non-interactive — including
every bootstrap-dispatched run — defaults to auto-generated.

**Prompt conventions:**

- Yes/no prompts are **case-insensitive**: `y`, `Y`, `yes`, `YES` all mean
  yes; `n`, `N`, `no`, `NO` all mean no.
- The **uppercase letter** in the hint indicates the default: `[Y/n]` →
  Enter defaults to yes, `[y/N]` → Enter defaults to no.
- Pressing **Enter** without typing accepts the default.

---

## Prerequisites

**OS:** Linux (Debian/Ubuntu with systemd recommended).

Prerequisites are installed **just-in-time, driven by selection**. Each step
ensures only its own prerequisites; skipped steps install nothing. A
`--tool=litellm` install never installs bun, npm, or bubblewrap.

| Step | Ensures |
|------|---------|
| `bootstrap.sh` | git, python3, curl, jq |
| `01_env.sh` | python3, git |
| `02_litellm.sh` | curl, docker + compose + daemon |
| `03a_opencode.sh` | curl, jq, bun |
| `03b_codex.sh` | curl, npm/node, jq, bubblewrap |
| `03c_claude_code.sh` | curl, npm/node, jq |
| `03d_pi.sh` | curl, jq, node ≥22.23.4 + npm (NodeSource when missing; pi-managed Node never satisfies the Node ensure) |
| `04_skills_mcps.sh` | curl, jq, node ≥22.23.4 + npm (auto-installed via NodeSource when bundles run) |
| `05_validate.sh` | curl, jq |

Standalone interactive runs prompt before each installation; non-interactive
shells (piped stdin, CI) auto-confirm — and every bootstrap-dispatched step
runs with prompts auto-accepted (bootstrap's own scope confirmation is the
single consent point). Each install runs under a spinner showing
what is being installed; the calling script's step header identifies which
script triggered it. Bootstrap prints a **prereq→tools mapping**
at the start for customer validation (e.g. `curl — bootstrap, litellm,
validate, opencode, codex, claude`). **Non-Debian systems** (RHEL, Alpine,
Arch): install equivalent packages manually — Docker daemon start requires
systemd.

---

## Loose-Coupling Contract

- Every step **self-sources `.env`** via `helpers/common.sh:source_env`. No
  script depends on another script's exports.
- Every step is **independently runnable** — e.g. `./scripts/03a_opencode.sh`
  works standalone (sources `.env`, resolves the master key, mints, writes
  config).
- **Optional steps (03a-03d)** are skipped per `--tool=`; skipping never
  breaks later steps. `05_validate.sh` receives `--skip-*` for skipped tools.
- Idempotent — safe to re-run. Immutable secrets are preserved; existing
  containers, configs, and valid virtual keys are reused.

---

## Idempotency & Re-run

- If any step's precondition is already met, it skips and verifies the
  postcondition.
- Safe to re-run from any step. Never destroys data or regenerates immutable
  secrets (`LITELLM_MASTER_KEY`, `LITELLM_SALT_KEY`, `DB_PASSWORD`).
- `01_env.sh --force` regenerates all secrets (for key rotation), except
  `DB_PASSWORD` when the postgres volume exists (kept — see above).
- Missing secrets are regenerated individually (with a warning naming each
  one) — the other secrets are preserved. `DB_PASSWORD` is the exception:
  if it is missing while the postgres volume `litellm_postgres_data` exists,
  `01_env.sh` fails with the recovery steps instead of generating a
  password the volume would reject.

---

## Recovery

| FAIL pattern | Recovery |
|--------------|----------|
| `.env not found` / `placeholder value` | Re-run `01_env.sh` |
| `services running` + `expected 4` | `docker compose up -d`, wait 30s, retry |
| `liveness probe returned` | `docker compose logs litellm --tail 50` |
| `Inference smoke test` + `did not respond` | Re-validate MaaS key; check logs |
| opencode issues (`opencode not found`, config) | Re-run `03a_opencode.sh` |
| Codex issues (`codex not found`, config) | Re-run `03b_codex.sh` |
| Claude Code issues (`claude not found`, config) | Re-run `03c_claude_code.sh` |
| Pi issues (`pi not found`, config) | Re-run `03d_pi.sh` |
| `Prometheus not reachable` | `docker compose up -d prometheus`, wait 10s |
| `/metrics endpoint not responding` | `docker compose restart litellm`, wait 15s |
| `Grafana not reachable` | `docker compose up -d grafana`, wait 20s |

WARN messages (e.g. `litellm_config.yaml not found`, `unhealthy_count > 0`,
deployment drift) do NOT cause non-zero exit — they are advisory.

After recovery, re-run `05_validate.sh` **once**. If it still fails, escalate
with full output.

---

## Upgrade

```bash
curl -fsSL https://raw.githubusercontent.com/wallacelw/oh-my-coding-maas-gateway/main/scripts/bootstrap.sh | bash
```

Same one-liner as install — bootstrap detects the existing repo, pulls
updates, **homologates every component to the newly pulled repo's
reviewed versions** (`update.sh --all` — a clean no-op when the pull
brought no pin changes), and re-runs idempotently. Equivalent manual form:

```bash
cd /home/oh-my-coding-maas-gateway
git pull
./scripts/bootstrap.sh
```

- Bootstrap preserves `LITELLM_MASTER_KEY`, `LITELLM_SALT_KEY`, `DB_PASSWORD`,
  `GRAFANA_ADMIN_PASSWORD`, `PROMETHEUS_RETENTION` from existing `.env`.
- Config is regenerated from templates — new options picked up automatically.
- Docker Compose recreates containers; data volumes preserved.
- If `git pull` fails: interactive mode asks "Reset to origin/main? (y/n)".
  In non-interactive mode (`-y` or no TTY), bootstrap prints a loud warning
  counting the local commits and uncommitted changes being discarded, then
  resets to `origin/main` and continues.
- **Grafana dashboard updates:** hard-restart to pick up provisioning:
  `docker compose restart grafana`.

After upgrade, restart opencode if it's running (exit with `/exit` or Ctrl+C,
start fresh — plugin/preset changes are not hot-reloaded). A v1→v2 opencode
upgrade re-runs `./scripts/03a_opencode.sh`, which upgrades the binary in place
and rewrites the v2 config; existing v1 sessions keep running until restarted.
After a virtual-key rotation, also restart opencode — a running session's
subagent spawns carry the key captured at session start.

**Upgrade is complete when `05_validate.sh` exits 0.**

### Updating coding tools

The install scripts skip tools that are already installed. To check and
update individual components, use the standalone update script. It
**homologates** the live stack to the repo's reviewed component versions —
the coding tools pinned in `helpers/versions.sh`
(`OPENCODE`/`CODEX`/`CLAUDE_CODE`/`PI_VERSION`), slim + the agent bundles
in `versions.sh`, and Docker images by their `docker-compose.yml` pin —
never to upstream latest: a component only moves through its own review
(changelog check → validation), which bumps the pin; `update.sh` is the
sole applier and never mutates repo files or commits. Upstream latest is
shown (dim, informational) as the review trigger. Components are grouped
into two categories:

- **Coding Tools** — opencode, oh-my-opencode-slim, Codex CLI, Claude
  Code, Pi agent, plus two **bundle-pin drift rows** (`rea-agents`,
  `@drawio/mcp`): display-only, showing the installed version against the
  repo pin (`helpers/versions.sh`) — never auto-updatable; pins move via
  repo releases, and drift is restored with
  `./scripts/04_skills_mcps.sh --refresh-only`
- **Infrastructure** — LiteLLM, Grafana, Prometheus (the compose pin is
  the homologated version — `update.sh` applies it: pull + restart);
  PostgreSQL (pinned, display-only — never auto-updated)
- **Version display** — shows the project version and a per-component
  current-vs-homologated table (Docker rows show the running container's
  tag as current, so an un-applied pin edit is visible)

```bash
./scripts/update.sh              # interactive: show grouped table, select which to update
./scripts/update.sh --check      # show the homologation table only
./scripts/update.sh --all        # update all components to their homologated versions
./scripts/update.sh --dry-run    # show what would be updated, no changes
./scripts/update.sh --no-validate  # skip the post-update validation offer (for callers that run their own)
./scripts/update.sh --selftest   # run the update decision-logic fixtures (no network, no updates)
```

This does NOT touch passwords, API keys, or virtual keys — it updates
binaries, npm packages, and Docker images to the pinned versions and, for
Docker images, pulls and restarts the affected service. pi's dev-managed
self-updater is the one path that delivers upstream latest (it cannot
pin); npm installs honor the pin.

---

## Uninstall

`scripts/uninstall.sh` removes all or part of the installation.

| Flags | What it removes |
|-------|-----------------|
| `--tool=opencode` | opencode agent (binary, config, CLI/service state, `~/.cache`/`~/.local/share`/`~/.local/state` opencode dirs, skills, bundle registrations, `.bashrc` entries) |
| `--tool=opencode,codex` | Subset of agent configs |
| `--tool=all` | All agent configs |
| `--bundles` `--tool=<t\|all>` | Remove only REA/drawio bundle artifacts (MCP registrations + skills); binaries/configs intact. |
| `--docker` | Docker containers + volumes + images |
| `--repo` | This repo (`.env`, configs, scripts — copy any `dump.sql` DB dumps you want to keep elsewhere first) |
| `--all` | Everything above |
| `--dry-run` | Preview without deleting |
| `--yes` | Skip confirmation |

No flags → interactive menu. Configs and `.bashrc` entries are removed.
Binaries (opencode, codex, claude, pi) and runtimes (bun, pi-node) are
removed where possible — npm binaries installed with sudo may survive
(uninstall warns and prints the remaining path; remove those manually).
opencode's session data (`~/.local/share/opencode`) is prompted — kept
by default, like the other three tools' session data; `--yes` removes it.
The `.env` virtual-key records are preserved (the keys survive in the
DB — a reinstall reuses them).

```bash
./scripts/uninstall.sh --all --dry-run   # preview
./scripts/uninstall.sh --tool=opencode   # remove one agent
./scripts/uninstall.sh --all --yes       # remove everything, no prompt
```

---

## After Install

Restart your shell (or open a new terminal) to clear exported environment
variables and apply all changes:

```bash
exec "$SHELL"
```

Then run your coding tool:

```bash
opencode          # or:  codex  or:  claude --bare  or:  pi
```

### Using opencode

```bash
opencode
```

Two presets ship — `LiteLLM-Default` (default, proxied) and
`Huawei-MaaS-Default` (direct to MaaS). The preset and agent→model mapping is
in [REFERENCE.md § Presets](./REFERENCE.md#presets) and
[§ Agent → Model Mapping](./REFERENCE.md#agent--model-mapping). Paste a
screenshot (Ctrl-V) to route it to the observer agent.

If opencode was already running, exit it first (`/exit` or Ctrl+C).

Websearch is enabled by default — tinyfish is the zero-key provider
(`websearch: {provider: "tinyfish"}` in `opencode.json`), allowed by the ordered
`permissions` array entry `{action: "websearch", resource: "*", effect: "allow"}`.
A paid provider (exa/tavily/firecrawl/parallel) can be added later via its env var.

### Using Codex CLI

```bash
codex
codex --model deepseek-v4.1-flash-1017  # fast, cost-efficient, accepts image input
codex --model glm-5.3                   # deepest reasoning
```

### Using Claude Code CLI

```bash
claude --bare
claude --bare --model claude-deepseek-v4.1-flash-1017  # fast, cost-efficient, accepts image input
claude --bare --model claude-glm-5.3                   # deepest reasoning
```

### Using Pi agent

```bash
pi
# Switch model at runtime via Pi's model selection UI
# For cost-efficient operation: select deepseek-v4.1-flash-1017 in the model picker
```

### Monitoring

- **Grafana:** `http://127.0.0.1:3000` — 43-panel dashboard (7 row headers +
  36 visualization panels). Login: admin / your Grafana password from .env.
  7 sections: At-a-glance, Errors & Health, Rate Limits & Capacity, Latency,
  Tokens, Cache, Cost & Budget. Time window selectable (default 1h).
- **LiteLLM Admin UI:** `http://127.0.0.1:4000/ui` — view deployments, virtual
  keys, spend, budgets. Login: the admin account you create once via the UI's
  `/user/update` (e.g. `admin@localhost.dev`) — record its password in `.env`
  as `LITELLM_UI_PASSWORD` (LiteLLM Gateway section; placeholder until filled).
  Env-credential login is disabled; the master key cannot sign in to the UI.
  Note: on first login the dashboard **forces a password change** (admin-set
  passwords are flagged "temporary" — "Your password must be changed before
  you can use the dashboard"). After changing it, update the
  `LITELLM_UI_PASSWORD` record in `.env` to match (the DB hash is
  authoritative; `.env` is the record).
- **Prometheus:** `http://127.0.0.1:9090` — raw metrics.

### Remote Access

All ports bind to `127.0.0.1` by default. For SSH port forwarding (recommended)
and binding to all interfaces, see
[REFERENCE.md § Remote Access](./REFERENCE.md#remote-access).

### Services

Service URLs, auth, and purposes are catalogued in
[REFERENCE.md § Endpoints](./REFERENCE.md#endpoints); observability services
are in [§ Observability](./REFERENCE.md#observability).

### Coding Tools

Per-tool activation commands, API formats, and config locations are in
[REFERENCE.md § Endpoints](./REFERENCE.md#endpoints). Each tool gets its own
virtual key with unlimited budget and access to all models; opencode also gets
2 presets and 8 agents via the oh-my-opencode-slim plugin.

### Install Modes

Interactive menu appears when you run bootstrap. Or use `--tool=` flag:

| Choice | Flag | What gets installed |
|--------|------|-------------------|
| 1 (default) | `--tool=all` | LiteLLM + all coding tools |
| 2 | `--tool=litellm` | LiteLLM proxy only |
| 3 | `--tool=opencode` | LiteLLM + opencode |
| 4 | `--tool=codex` | LiteLLM + Codex CLI |
| 5 | `--tool=claude` | LiteLLM + Claude Code CLI |
| 6 | `--tool=pi` | LiteLLM + Pi agent |
| 7 | Interactive | Custom — toggle each component on/off |

### Companion Skill

During installation (step 04), bootstrap installs (default-on) SKILL.md (plus
the REA/drawio bundles) into each detected coding agent — bootstrap's scope
menu asks about them explicitly (default yes); non-interactive runs install
with defaults (opt out via `--no-skill`/`--no-bundles`); standalone
interactive runs of 04 show the full bundle menu.
This gives your agents operational guidance for the gateway.

| Tool | Skill location | How to invoke |
|------|---------------|---------------|
| opencode | `~/.config/opencode/skills/oh-my-coding-maas-gateway/SKILL.md` | Automatic (agent reads skill) |
| Codex CLI | `~/.codex/skills/oh-my-coding-maas-gateway/SKILL.md` | Automatic (agent reads skill) |
| Pi agent | `~/.pi/agent/skills/oh-my-coding-maas-gateway/SKILL.md` | `/skill:oh-my-coding-maas-gateway` |
| Claude Code | `~/.claude/skills/oh-my-coding-maas-gateway/SKILL.md` | Automatic (agent reads skill) |

```bash
./scripts/04_skills_mcps.sh --yes    # install skills + bundles manually anytime
```
