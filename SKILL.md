---
name: oh-my-coding-maas-gateway
description: Operational companion for the oh-my-coding-maas-gateway LiteLLM proxy stack. Provides context and commands for health checks, validation, upgrades, key/model management, debug routing, metrics, and recovery.
---

# oh-my-coding-maas-gateway — Operational Companion

Operational companion for a self-hosted LiteLLM proxy routing Huawei MaaS
models to opencode, Codex CLI, Claude Code CLI, and Pi agent with virtual
keys, dual-format (OpenAI + Anthropic) routing, and Prometheus + Grafana
observability.

## When Invoked

Present this menu. Default (just press Enter) loads context without action:

```
What would you like to do?

  1) Health check      — quick status of all services
  2) Run validation    — full end-to-end validation
  3) Upgrade           — check for and apply updates
  4) Uninstall         — remove all or part of the gateway
  5) Install skill     — install a new skill into all agents
  6) Mint new keys     — add MaaS or virtual keys

  Choice [1-6] or Enter for context only:
```

After completing an action, ask if they need anything else. For anything
not in the menu (model management, debug routing, metrics), respond using
the reference sections below.

## Project Location

The gateway is at `/home/oh-my-coding-maas-gateway` (the default install
location). `cd` there first:

```bash
cd /home/oh-my-coding-maas-gateway
```

If installed elsewhere, locate the repo by finding the directory that
contains `scripts/05_validate.sh`. This skill file is copied on its own when
installed (install-skill.sh copies only SKILL.md); the `REFERENCE.md` and
`INSTALLATION.md` links below point to those files in the repo root, not to
siblings of the installed copy. The key commands and flags are inlined in
this file — the links are for the full reference when the repo is present.

## Available Scripts

Script names and the flags you need day-to-day. For the full per-script
reference (purpose, domain, behavior), see [REFERENCE.md in the repo root — § Scripts](./REFERENCE.md#scripts).

| Script | Key flags |
|--------|-----------|
| `scripts/bootstrap.sh` | `--tool=`, `--virtual-key=`, `--api-key=`, `-y`/`--yes`, `--dry-run`, `--no-skill`, `--no-bundles` |
| `scripts/update.sh` | `--check`, `--all`, `--dry-run`, `--no-validate`, `--selftest` |
| `scripts/04_skills_mcps.sh` | `--yes`, `--dry-run`, `--no-skill`, `--no-rea`, `--no-drawio`, `--refresh-only`, `--strict`, `--skip-<tool>`, `--remove [--skill] [--rea] [--drawio] [--tool=LIST] [--purge]` |
| `scripts/05_validate.sh` | `--litellm-only`, `--opencode-only`, `--codex-only`, `--claude-code-only`, `--pi-only`, `--skip-opencode`, `--skip-codex`, `--skip-claude-code`, `--skip-pi`, `--skip-bundles`, `--dry-run` |
| `scripts/install-skill.sh` | `--name=`, `--source=`, `--dry-run` |
| `scripts/uninstall.sh` | `--tool=`, `--docker`, `--repo`, `--all`, `--dry-run`, `--yes`, `--bundles` |
| `scripts/02_litellm.sh` | `--routing-strategy=`, `--dry-run` |
| `scripts/01_env.sh` | `--force`, `--dry-run` |

## Services

Service URLs, auth, and endpoints are catalogued in
[REFERENCE.md in the repo root — § Endpoints](./REFERENCE.md#endpoints);
observability services are in
[the same file — § Observability](./REFERENCE.md#observability).

---

## Option 1: Health Check

```bash
docker compose ps
curl -sf http://127.0.0.1:4000/health/liveliness && echo "LiteLLM: healthy" || echo "LiteLLM: unhealthy"
curl -sf http://127.0.0.1:3000/api/health && echo "Grafana: healthy" || echo "Grafana: unhealthy"
```

Report: how many containers are running, which are healthy, any issues.
If problems found, suggest fixes from the Recovery table below.

## Option 2: Run Validation

```bash
./scripts/05_validate.sh
```

If failures occur, match them against the Recovery table, suggest the fix,
and offer to run it. WARN messages are advisory only.

## Option 3: Upgrade

Run the same one-liner as install — bootstrap detects the existing install,
pulls updates, and re-runs idempotently (secrets and data preserved). Restart
any running coding tools afterward; if Grafana looks stale, run
`docker compose restart grafana`. See
[INSTALLATION.md in the repo root — § Upgrade](./INSTALLATION.md#upgrade)
for the full procedure and
[the same file — § Updating coding tools](./INSTALLATION.md#updating-coding-tools)
for `./scripts/update.sh` (individual component checks and updates).

## Option 4: Uninstall

`./scripts/uninstall.sh` removes all or part of the installation. Preview with
`--all --dry-run`, remove one agent with `--tool=<t>`, remove everything with
`--all`. See [INSTALLATION.md in the repo root — § Uninstall](./INSTALLATION.md#uninstall) for all
flags.

## Option 5: Install Skill

Install a **new** skill (not this companion) into all detected coding agents.

**Step 1**: Ask the user for:
- **Skill name** — a short directory name (e.g. `my-deploy-skill`)
- **Source** — a local file path or URL to a SKILL.md file

**Step 2**: Preview what would be installed:
```bash
./scripts/install-skill.sh --name=<name> --source=<source> --dry-run
```

**Step 3**: If the user confirms, install:
```bash
./scripts/install-skill.sh --name=<name> --source=<source>
```

This installs into all detected agents:
- opencode: `~/.config/opencode/skills/<name>/SKILL.md`
- codex: `~/.codex/skills/<name>/SKILL.md`
- pi: `~/.pi/agent/skills/<name>/SKILL.md`
- claude: `~/.claude/skills/<name>/SKILL.md`

**Step 4**: Remind the user to restart their coding agents for the new
skill to be discovered.

## Option 6: Mint New Keys

Ask the user which type of key:

**a) Rotate the Huawei MaaS API key (the single upstream key)**

The gateway uses one upstream MaaS key. The upstream rate-limit pool is
per account per model — additional keys do not multiply quota — so this
procedure rotates rather than adds.

**Step 1**: Create the new key in the ModelArts console (region
ap-southeast-1). It takes a few minutes to become valid; keys are
region-locked and shown only once — save it immediately.

**Step 2**: Update `.env`:
```bash
sed -i 's|^HUAWEI_MAAS_API_KEY=.*|HUAWEI_MAAS_API_KEY="sk-the-new-key"|' .env
```

**Step 3**: Restart LiteLLM (the config references the key via
`os.environ/HUAWEI_MAAS_API_KEY`):
```bash
docker compose restart litellm
```

**Step 4**: Verify:
```bash
./scripts/05_validate.sh
```

**Step 5**: Once confirmed working, delete the old key in the ModelArts
console — deletion invalidates it immediately.

**b) Mint a LiteLLM virtual key**

This creates a new virtual key for an additional coding tool or custom
integration. Each virtual key has its own budget and access control.

**Step 1**: Ask the user for:
- **Key alias** — a name for the key (e.g. `my-tool`)
- **Budget** — max spend in USD, or 0 for unlimited

**Step 2**: Read the master key from `.env`:
```bash
MASTER_KEY=$(grep '^LITELLM_MASTER_KEY=' .env | cut -d= -f2 | tr -d '"')
```

**Step 3**: Mint the key (omitting `models` grants access to all models,
matching `scripts/helpers/keys.sh`):
```bash
curl -X POST http://127.0.0.1:4000/key/generate \
  -H "Authorization: Bearer $MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"key_alias": "<alias>", "max_budget": <budget>}'
```

Note: unlike `keys.sh`, this raw curl does not rotate — re-minting an
existing alias leaves the previous key active. Disable the old key via
the Admin UI (`http://127.0.0.1:4000/ui`) if rotating.

**Step 4**: Show the returned key to the user and tell them to use it as
the API key in their tool's config.

**Step 5**: Remind the user they can view all keys at
`http://127.0.0.1:4000/ui` (login: the admin account created via /user/update — password recorded in .env as LITELLM_UI_PASSWORD, LiteLLM Gateway section; env-credential login is disabled, the master key cannot sign in).

**Where keys live**: the four coding-tool virtual keys are recorded in
`.env` (the Coding Tools section — the single credential record).
Re-running the matching 03x script re-mints and re-records a key when
needed (e.g. after `uninstall.sh --docker` or a master-key rotation).

---

## Model Management

Models are in `scripts/helpers/models.sh`. Format:
```
model_name:tpm:rpm:max_tokens:max_input:max_output:input_cost:output_cost:cache_read_cost:cache_creation_cost
```
`max_tokens` is the max OUTPUT (LiteLLM cost-map semantics); `max_input`
is the context window. `cache_read_cost` and `cache_creation_cost` are 0
for models without cache support. The `tpm`/`rpm` values are the
account-scoped upstream pool (per model per account — shared across keys
and endpoints), declared on each deployment.
Off-peak pricing is configured separately in the `OFF_PEAK_PRICING` array
(format: `model_name|<off_peak_pricing JSON object>` — the complete
LiteLLM block, emitted verbatim into model_info: `hours_utc` for simple
schedules, or `windows` + `weekday_timezone` for weekday schedules,
plus the rate fields). Only models with off-peak pricing are listed;
rates are absolute values. Models whose `huawei_maas/` cost-map row the
installed LiteLLM does not ship yet are listed in
`COST_MAP_PENDING_MODELS` — their OpenAI-format deployment carries a
full model_info block (02 emits it; 05 validates it against the
catalog) until a litellm bump ships the row, then the entry is removed.

Current models: `glm-5.3`, `deepseek-v4.1-flash-1214`.

**List models**:
```bash
sed -n '/^MODELS=(/,/^)/p' scripts/helpers/models.sh | grep -E '^[[:space:]]*"' | sed 's/^[[:space:]]*"//; s/:.*//' | sort
```

**Add a model**: add a line to the `MODELS` array in `scripts/helpers/models.sh`
(the LiteLLM `config.yaml` is emitted inline from this catalog), then update
`configs/opencode/opencode.json.template` and `configs/codex/model_catalog.json`
with the new model. If the model surfaces
reasoning (`reasoning_effort` pass-through or thinking mode), add it to the
`REASONING_MODELS` array. If it has off-peak
pricing, add it to the `OFF_PEAK_PRICING` array. If it accepts image input,
add it to the `VISION_MODELS` array and set `modalities` to include
`image` in `input` on its `opencode.json.template` entries. If the
installed LiteLLM's cost map lacks the model's `huawei_maas/` row
(check: `docker compose exec litellm python -c "from litellm import
model_cost; print('huawei_maas/<model>' in model_cost)"`), add it to
`COST_MAP_PENDING_MODELS` so 02 emits its full model_info on the
OpenAI-format deployment too. Update
`configs/opencode/oh-my-opencode-slim.json.template` only if agents should be
assigned the new model. Then regenerate (this creates 2 deployments per
model — one per format, single key):
```bash
./scripts/02_litellm.sh
./scripts/05_validate.sh
```

**Remove a model**: delete the line from `MODELS`, then same regenerate +
validate.

## Agent Parallelism

The stack's agents run work simultaneously at two levels — both
default-on, no configuration needed:

- **Tool level (within one agent turn)**: opencode executes every tool
  call from a single model response concurrently — this includes the
  slim plugin's agents (fixer, explorer, council seats, observer, …),
  not just the default agent. Verified live through the gateway (2.7.0):
  three `sleep 3` commands issued in one assistant message all started
  within 0.3s of each other and completed within 11ms of each other —
  a ~3s wall, not 9s serial. glm-5.3 tends to batch all calls into one
  message; deepseek-v4.1-flash-1214 often splits them into batches of
  2+1 across turns — the batching granularity is the model's choice,
  the execution is concurrent either way.
- **Subagent level (across agents)**: the slim plugin's subagents
  (council seats, parallel explorer/fixer lanes) run concurrently with
  each other — and each of those agents can itself run multiple tools
  concurrently.

The gateway passes this through transparently — the model simply emits
multiple `tool_calls` in one response; no special parameter is involved.
A per-model `parallelToolCalls` native option exists in opencode if a
model ever needs it disabled.

## Debug Routing

**401 errors**:
```bash
docker compose logs litellm --tail 100 | grep 401
```

**Slow/no response**:
```bash
curl -sf http://127.0.0.1:4000/health/liveliness
docker compose logs litellm --tail 100 | grep -i error
curl -sf 'http://127.0.0.1:9090/api/v1/query?query=litellm_request_total_latency_metric_sum' | jq .
```

**Inference smoke test**:
```bash
MASTER_KEY=$(grep '^LITELLM_MASTER_KEY=' .env | cut -d= -f2 | tr -d '"')
curl -X POST http://127.0.0.1:4000/v1/chat/completions \
  -H "Authorization: Bearer $MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "deepseek-v4.1-flash-1214", "messages": [{"role": "user", "content": "hi"}], "max_tokens": 5}'
```

## View Metrics

```bash
curl -sf 'http://127.0.0.1:9090/api/v1/query?query=litellm_proxy_total_requests_metric_total' | jq .
curl -sf 'http://127.0.0.1:9090/api/v1/query?query=litellm_spend_metric_total' | jq .
curl -sf 'http://127.0.0.1:9090/api/v1/query?query=rate(litellm_deployment_failure_responses_total[5m])' | jq .
```

Grafana: `http://127.0.0.1:3000` — 43-panel dashboard (7 row headers + 36 visualization panels).

## Verify Spend and Off-Peak Discount

LiteLLM tracks per-request spend in its database. Fetch recent requests with
the master key:

```bash
MASTER_KEY=$(grep '^LITELLM_MASTER_KEY=' .env | cut -d= -f2 | tr -d '"')
curl -s "http://127.0.0.1:4000/spend/logs" -H "Authorization: Bearer $MASTER_KEY" \
  | jq '[.[] | {model: .model_group, start: .startTime, spend: .spend,
                tokens_in: .prompt_tokens, tokens_out: .completion_tokens}] | .[0:10]'
```

The response is a bare JSON array, newest first, up to 10000 entries. A
`limit` query param is ignored — slice with jq as above. Each entry's
`startTime` is an ISO 8601 UTC string; `spend` is USD; `cache_hit` is a
string (`"True"`/`"False"`/`"None"`), not a boolean.

**Flush delay (litellm 1.115.0+)**: spend rows flush on a ~10s async
queue cadence (worst case ~25s) — a request made in the last few
seconds may not have a row yet. Wait ~15s before judging a
just-made request.

**Off-peak window**: deepseek-v4.1-flash-1214 bills at 50% of peak rates
off-peak: peak is workdays 09:00–12:00 and 14:00–18:00 Beijing time
(01:00–04:00 and 06:00–10:00 UTC); everything else — early mornings,
lunch, evenings, weekends, and Chinese public holidays — is off-peak.
glm-5.3 has flat pricing (no off-peak discount). LiteLLM checks the
window when the request completes, so a request started inside the
window bills at peak if it finishes outside it.

**Verify the discount**: recompute a request's cost from the peak rates and
compare — off-peak spend is exactly 50% (deepseek-v4.1-flash-1214) of the
peak cost for the same tokens. Worked example (small request, no cache):

```text
peak:      01:39 UTC  deepseek-v4.1-flash-1214  13 in / 38 out   → $0.0000495 = 13×$0.3/M  + 38×$1.2/M
off-peak:  23:58 UTC  deepseek-v4.1-flash-1214  13 in / 252 out  → $0.0001532 = 13×$0.15/M + 252×$0.6/M
```

Large requests rarely match the simple formula — cached input tokens are
billed at the (also discount-scaled) cache-hit rate. To verify the discount,
use small requests or compare spend-per-token across the window boundary.

If a request inside the off-peak window bills at 100% of peak, the running
container may have loaded a config without `off_peak_pricing` blocks — check
`configs/litellm/config.yaml` and `docker compose restart litellm`.

---

## Recovery

| Symptom | Fix |
|---------|-----|
| `.env not found` / `placeholder value` | `./scripts/01_env.sh` |
| Fewer than 4 containers running | `docker compose up -d`, wait 30s |
| LiteLLM liveness probe fails | `docker compose logs litellm --tail 50` |
| Inference smoke test fails | Check MaaS key in `.env`; `docker compose logs litellm --tail 100` |
| `opencode not found` / config issues | `./scripts/03a_opencode.sh` |
| `codex not found` / config issues | `./scripts/03b_codex.sh` |
| `claude not found` / config issues | `./scripts/03c_claude_code.sh` |
| `pi not found` / config issues | `./scripts/03d_pi.sh` |
| Prometheus not reachable | `docker compose up -d prometheus`, wait 10s |
| `/metrics` endpoint not responding | `docker compose restart litellm`, wait 15s |
| Grafana not reachable | `docker compose up -d grafana`, wait 20s |
| Docker daemon not running | `systemctl start docker` |
| Port 4000/3000/9090 in use | `lsof -i :<port>`, stop conflicting process |
| Need to preserve spend history before a reset | `docker compose exec -T db pg_dump --clean --if-exists -U llmproxy litellm > dump.sql` first — then `docker compose down -v` is safe |
| `git pull` conflicts on upgrade | `git stash && git pull && git stash pop` |
| Coding tool differs from its homologated version | `./scripts/update.sh --check` to see the table, then `./scripts/update.sh` to homologate |
| opencode config invalid or wrong shape (v1-era flat MCP block, `permission` object, `agent.*.disable`) | `./scripts/03a_opencode.sh` (rewrites the v2 config and migrates legacy MCP entries) |
| `opencode < 2.6.0` (validation floor failure) | `./scripts/03a_opencode.sh` (upgrades the binary in place) |
| Stale models in tool configs after a catalog change | `./scripts/03a_opencode.sh && ./scripts/03d_pi.sh` to regenerate configs from current catalog |
| Tool virtual key invalid (after `--docker`/`--all` uninstall or a master-key rotation) | Re-run the matching 03x script — it re-mints the key and re-records it in `.env` |

## Remote Access

All ports bind to `127.0.0.1` by default. See [REFERENCE.md in the repo root — § Remote Access](./REFERENCE.md#remote-access)
for SSH port forwarding and binding to all interfaces.
