#!/usr/bin/env bash
set -euo pipefail

# ─── 02_litellm.sh — LiteLLM proxy + observability (pipeline step 02, core) ──
#
# Domain:        LiteLLM proxy + observability (Prometheus + Grafana)
# Order:         02 (after .env — tools need the proxy live)
# Optional:      no (core, always runs)
# Description:   Generate configs/litellm/config.yaml from .env (N deployments
#                per model per format, dual OpenAI + Anthropic), check required
#                ports are free, and deploy the Docker Compose stack
#                (LiteLLM + PostgreSQL + Prometheus + Grafana). Waits for
#                LiteLLM to become healthy.
# Inputs:        .env (HUAWEI_MAAS_API_KEY, HUAWEI_MAAS_API_BASE,
#                HUAWEI_MAAS_ANTHROPIC_API_BASE)
# Outputs:       configs/litellm/config.yaml, running Docker Compose stack
# Standalone:    yes — ./scripts/02_litellm.sh
# ──────────────────────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$PROJECT_DIR/.env"
CONFIG_FILE="$PROJECT_DIR/configs/litellm/config.yaml"

source "$SCRIPT_DIR/helpers/prereqs.sh"
source "$SCRIPT_DIR/helpers/common.sh"
source "$SCRIPT_DIR/helpers/models.sh"
source "$SCRIPT_DIR/helpers/versions.sh"

# ── Parse args ──
ROUTING_STRATEGY="simple-shuffle"
DRY_RUN=false
for arg in "$@"; do
  case "$arg" in
    --routing-strategy=*) ROUTING_STRATEGY="${arg#--routing-strategy=}" ;;
    --dry-run)            DRY_RUN=true ;;
    *)
      echo "Usage: $0 [--routing-strategy=STRATEGY] [--dry-run]" >&2
      echo "  Strategies: simple-shuffle, least-busy, latency-based-routing, usage-based-routing, usage-based-routing-v2, cost-based-routing" >&2
      exit 1
      ;;
  esac
done

# ── Validate routing strategy (fail fast — an invalid value would only
# surface later as a LiteLLM startup failure) ──
case "$ROUTING_STRATEGY" in
  simple-shuffle|least-busy|latency-based-routing|usage-based-routing|usage-based-routing-v2|cost-based-routing)
    ;;
  *)
    log_error "Invalid routing strategy: '$ROUTING_STRATEGY'"
    log_dim "  Valid values: simple-shuffle, least-busy, latency-based-routing, usage-based-routing, usage-based-routing-v2, cost-based-routing"
    exit 1
    ;;
esac

log_step "Step 02 — LiteLLM proxy + observability"
[ "$DRY_RUN" = true ] && log_warn "DRY RUN — no changes will be made"

# ── Prerequisites (system-level, not LiteLLM-specific) ──
# Dry-run must be side-effect-free: never install packages or start daemons.
if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping prerequisite installs"
else
  prereq_ensure_apt "curl" curl curl "curl is needed for LiteLLM health checks and API calls"
  prereq_ensure_docker "Docker Engine runs the LiteLLM proxy, Prometheus, and Grafana containers"
fi

# ── Port conflict check ──
echo ""
log_info "Checking port conflicts (4000, 5432, 9090, 3000)..."
our_containers=""
our_containers_loaded=false
for port in 4000 5432 9090 3000; do
  port_in_use=false
  if command -v ss &>/dev/null && ss -tlnp 2>/dev/null | grep -qE "[:.]${port}([^0-9]|$)"; then
    port_in_use=true
  elif command -v netstat &>/dev/null && netstat -tlnp 2>/dev/null | grep -qE "[:.]${port}([^0-9]|$)"; then
    port_in_use=true
  fi
  if [ "$port_in_use" = true ] && [ "$DRY_RUN" != true ]; then
    # Look up this compose project's own containers (once) — the live
    # stack holds these ports on every re-run and must never be removed.
    if [ "$our_containers_loaded" != true ]; then
      our_containers="$(docker compose -f "$PROJECT_DIR/docker-compose.yml" ps --format '{{.Name}}' 2>/dev/null || true)"
      our_containers_loaded=true
    fi
    # Any container publishing on this port: ours (live), stale litellm_*, or foreign
    port_containers=$(docker ps --filter "publish=${port}" --format '{{.Names}}' 2>/dev/null || true)
    if [ -n "$port_containers" ]; then
      # for-loop (not a pipe) so `exit 1` terminates the script, not a subshell
      for c in $port_containers; do
        if printf '%s\n' "$our_containers" | grep -qxF "$c"; then
          log_dim "Port $port held by this stack's container $c — compose will handle it"
        elif [[ "$c" == litellm_* ]]; then
          log_warn "Port $port held by stale LiteLLM container: $c — removing it"
          docker rm -f "$c" 2>/dev/null || true
        else
          log_error "Port $port held by foreign container '$c' — refusing to remove."
          log_dim "  Stop it manually: docker stop $c"
          exit 1
        fi
      done
    else
      log_warn "Port $port is already in use by a non-Docker process. Docker Compose may fail."
    fi
  fi
done

# ── Load .env ──
if [ ! -f "$ENV_FILE" ]; then
  log_error ".env not found. Run scripts/01_env.sh first."
  exit 1
fi
source_env "$PROJECT_DIR"

# ── Fail fast on endpoint base vars ──
# The emitted config references these via os.environ/ indirection; an unset
# var deploys a config whose deployments resolve an empty base (the key
# pre-flight below would still validate against the hardcoded fallback and
# pass, masking the gap).
for base_var in HUAWEI_MAAS_API_BASE HUAWEI_MAAS_ANTHROPIC_API_BASE; do
  if [ -z "${!base_var:-}" ]; then
    log_error "$base_var is not set. Add it to .env (run scripts/01_env.sh) — the LiteLLM config references it via os.environ/."
    exit 1
  fi
done

# ── Validate the MaaS key ──
if [ "$DRY_RUN" != true ]; then
  MAAS_KEY_VAL="${HUAWEI_MAAS_API_KEY:-}"
  if [ -z "$MAAS_KEY_VAL" ]; then
    log_error "HUAWEI_MAAS_API_KEY is not set in .env. Run scripts/01_env.sh."
    exit 1
  fi
  if echo "$MAAS_KEY_VAL" | grep -qi 'change-me\|replace\|xxx'; then
    log_error "HUAWEI_MAAS_API_KEY still has a placeholder value."
    exit 1
  fi
else
  log_dim "Dry-run: skipping MaaS key presence checks"
fi

# ── Model catalog ──
# (Sourced from helpers/models.sh)
MODEL_COUNT=${#MODELS[@]}
TOTAL_DEPLOYMENTS=$((MODEL_COUNT * 2))

# ── Config generation target ──
# BACKUP is set only when the generated config differs from the live one
# (compare-before-write below) — an unchanged rerun creates no backup and
# rewrites nothing, killing identical config.yaml.bak.* churn.
BACKUP=""

# Look up off-peak pricing for a model from OFF_PEAK_PRICING array
# ── Validate catalog before generating config ──
# (the catalog predicates get_off_peak_pricing / supports_reasoning /
#  supports_vision / supports_assistant_prefill live in helpers/models.sh,
#  shared with 05's checks)
if ! validate_catalog; then
  log_error "Model catalog validation failed — fix models.sh before proceeding"
  exit 1
fi

# ── Branding ──
# Huawei logo (Wikipedia-hosted render): Admin UI chrome (ui_theme_config)
# AND the per-model provider icon (model_info.logo_url — the UI derives
# icons from the model-string prefix, huawei_maas has no shipped icon, and
# logo_url is the supported per-model override; see the 1c review dossier).
HUAWEI_LOGO_URL="https://upload.wikimedia.org/wikipedia/en/thumb/0/04/Huawei_Standard_logo.svg/3840px-Huawei_Standard_logo.svg.png"

# ── Generate config ──

# emit_model_info_fields <model_entry>
#   The shared cost/limit/capability/off-peak model_info fields, emitted by
#   both formats' full blocks (the Anthropic passthrough always; the OpenAI
#   deployment only for COST_MAP_PENDING_MODELS — see emit_deployment).
emit_model_info_fields() {
  local model_entry="$1"
  local model_name tpm rpm max_tokens max_input max_output input_cost output_cost cache_read_cost cache_creation_cost OFF_PEAK
  IFS=':' read -r model_name tpm rpm max_tokens max_input max_output input_cost output_cost cache_read_cost cache_creation_cost <<< "$model_entry"
  echo "      max_tokens: $max_tokens"
  echo "      max_input_tokens: $max_input"
  echo "      max_output_tokens: $max_output"
  echo "      input_cost_per_token: $input_cost"
  echo "      output_cost_per_token: $output_cost"
  if [ "${cache_read_cost:-0}" != "0" ]; then
    echo "      cache_read_input_token_cost: $cache_read_cost"
  fi
  if [ "${cache_creation_cost:-0}" != "0" ]; then
    echo "      cache_creation_input_token_cost: $cache_creation_cost"
  fi
  # Off-peak pricing (if configured for this model). The catalog entry is a
  # complete off_peak_pricing JSON object (models.sh) — YAML accepts JSON as
  # a flow mapping, so it is emitted verbatim (hours_utc, windows, weekday_
  # timezone, and the rate fields in one line).
  OFF_PEAK=$(get_off_peak_pricing "$model_name") || true
  if [ -n "$OFF_PEAK" ]; then
    echo "      off_peak_pricing: $OFF_PEAK"
  fi
  # Capability flags and metadata
  echo "      mode: chat"
  echo "      supports_function_calling: true"
  if [ "${cache_read_cost:-0}" != "0" ]; then
    echo "      supports_prompt_caching: true"
  else
    echo "      supports_prompt_caching: false"
  fi
  if supports_reasoning "$model_name"; then
    echo "      supports_reasoning: true"
  else
    echo "      supports_reasoning: false"
  fi
  if supports_vision "$model_name"; then
    echo "      supports_vision: true"
  else
    echo "      supports_vision: false"
  fi
  # Assistant prefill: emitted only when supported (mirrors the native
  # huawei_maas cost-map rows; absent = false)
  if supports_assistant_prefill "$model_name"; then
    echo "      supports_assistant_prefill: true"
  fi
  echo "      description: \"$model_name on Huawei Cloud MaaS\""
  echo "      organization: Huawei Cloud"
}

# emit_deployment <model_entry> <name_prefix> <provider_prefix> <api_base_env> <bridge>
#   Emits one model_list deployment. <bridge> = true adds the Responses-API
#   bridge (use_chat_completions_api) for the OpenAI-format deployments.
# Emits one LiteLLM deployment block. bridge="true" adds use_chat_completions_api
# (OpenAI format only): the documented /v1/responses → /chat/completions bridge —
# Responses-API clients (Codex CLI) get converted to /chat/completions, the only
# upstream format huawei_maas supports. Inert for chat-completions clients.
emit_deployment() {
  local model_entry="$1" name_prefix="$2" provider_prefix="$3" api_base_env="$4" bridge="$5"
  local model_name tpm rpm max_tokens max_input max_output input_cost output_cost cache_read_cost cache_creation_cost
  IFS=':' read -r model_name tpm rpm max_tokens max_input max_output input_cost output_cost cache_read_cost cache_creation_cost <<< "$model_entry"

  echo "  - model_name: ${name_prefix}${model_name}"
  echo "    litellm_params:"
  echo "      model: ${provider_prefix}${model_name}"
  echo "      api_base: os.environ/${api_base_env}"
  echo "      api_key: os.environ/HUAWEI_MAAS_API_KEY"
  if [ "$bridge" = "true" ]; then
    echo "      use_chat_completions_api: true"
  fi
  echo "      tpm: $tpm"
  echo "      rpm: $rpm"
  # model_info: only the Anthropic-format (claude-*) passthrough needs
  # pricing/limits/capability declarations — LiteLLM does not know
  # "custom_openai/<model>" so those must be declared manually. The OpenAI-format
  # deployments use the native huawei_maas/<model> provider, whose cost-map
  # entry supplies pricing, limits, capabilities, and off-peak pricing —
  # their model_info carries ONLY the display logo_url (the Admin UI derives
  # the provider icon from the model-string prefix; huawei_maas and
  # custom_openai have no shipped icon, so without the override the row shows
  # a generic letter avatar). EXCEPTION: models in COST_MAP_PENDING_MODELS
  # (models.sh) — the installed LiteLLM's cost map does not carry their
  # huawei_maas row yet, so their OpenAI deployment emits the full block too
  # (emit_model_info_fields); when a litellm bump ships the row, the entry is
  # removed there and this collapses back to logo_url-only.
  # The claude-* deployments use custom_openai/ + the native /v1/messages
  # passthrough opt-in (supported_endpoints containing /v1/messages):
  # LiteLLM forwards the Anthropic body UNCHANGED to {api_base}/v1/messages
  # instead of translating — cache_control breakpoints survive the wire
  # (MaaS's anthropic endpoint honors explicit system-block prefix caching
  # for >= ~2048-token prefixes; the anthropic/ SDK transform strips them —
  # council-verified 2026-12-16). cache_control_ttl keeps Anthropic
  # cache_control extensions intact (empirically required on 1.113.2;
  # re-verified on 1.115.0 at the 2.6.10 bump — the warm continued turn
  # read 15,360 of 15,662 tokens through the passthrough).
  # use_chat_completions_api above is unrelated: it is the Responses-API
  # bridge, not a model_info substitute.
  if [ "$provider_prefix" = "custom_openai/" ]; then
    echo "    model_info:"
    echo "      logo_url: \"$HUAWEI_LOGO_URL\""
    echo "      supported_endpoints: [\"/v1/chat/completions\", \"/v1/messages\"]"
    echo "      cache_control_ttl: true"
    emit_model_info_fields "$model_entry"
  elif is_cost_map_pending "$model_name"; then
    echo "    model_info:"
    echo "      logo_url: \"$HUAWEI_LOGO_URL\""
    emit_model_info_fields "$model_entry"
  else
    echo "    model_info:"
    echo "      logo_url: \"$HUAWEI_LOGO_URL\""
  fi
  echo ""
}

# Render to a temp file first: dry-run diffs it against the live config and
# discards it; a real run compares then either leaves the live config
# byte-identical (no backup, no rewrite) or backs it up and replaces it. The
# live config is bind-mounted into the running LiteLLM container.
CONFIG_OUT=$(mktemp)
trap 'rm -f "$CONFIG_OUT"' EXIT

{
  echo "model_list:"
  echo ""
  echo "  # ───────── Huawei MaaS OpenAI Models (1 deployment per model, ${MODEL_COUNT} total) ───────────"
  echo "  # (Anthropic section below adds an equal batch — total: 2 × ${MODEL_COUNT})"
  echo "  # Each deployment declares the full account-scoped pool (RPM/TPM per"
  echo "  # model per account — shared across keys and endpoints; see models.sh)."
  echo ""

  for model_entry in "${MODELS[@]}"; do
    emit_deployment "$model_entry" "" "huawei_maas/" "HUAWEI_MAAS_API_BASE" "true"
  done

  echo ""
  echo "  # ───────── Huawei MaaS Anthropic Models (for Claude Code CLI) ───────────"
  echo "  # Anthropic-compatible endpoint (/anthropic/v1/messages)"
  echo "  # Prefixed with claude- to avoid routing conflicts with OpenAI deployments"
  echo "  # (LiteLLM routes by model_name; same name for both formats causes"
  echo "  #  /v1/messages to sometimes hit the OpenAI deployment, losing content)"
  echo "  # Shares the account-scoped RPM/TPM pool with the OpenAI deployment of"
  echo "  # the same model — simultaneous max use of both formats can exceed it."
  echo ""

  for model_entry in "${MODELS[@]}"; do
    emit_deployment "$model_entry" "claude-" "custom_openai/" "HUAWEI_MAAS_ANTHROPIC_API_BASE" "false"
  done

  echo ""
  echo "litellm_settings:"
  echo "  num_retries: 3 # proxy-level retry default; cross-deployment failover is router_settings.num_retries"
  echo "  request_timeout: 600 # full request: 10 min"
  echo "  stream_timeout: 60 # TTFT only: 60s"
  echo "  drop_params: True"
  echo "  json_logs: true # structured container logs (prod.md)"
  echo "  callbacks: [\"prometheus\"]"
  echo "  prometheus_initialize_budget_metrics: true"
  echo "  require_auth_for_metrics_endpoint: false"
  echo "  ui_theme_config:"
  echo "    logo_url: \"$HUAWEI_LOGO_URL\""
  echo "    favicon_url: \"$HUAWEI_LOGO_URL\""
  echo ""
  echo "router_settings:"
  echo "  routing_strategy: $ROUTING_STRATEGY"
  echo "  num_retries: 2 # 3 attempts max — with one deployment per model_name, more retries only amplify upstream 429 storms"
  echo "  cooldown_time: 5 # LiteLLM default; bounds any cooldown blast radius (inert for 429s: no policy → lone-deployment protection)"
  echo "  allowed_fails: 1 # non-429 failures before cooldown (5s window)"
  echo "  enable_pre_call_checks: true # pre-call context-window filtering (NOT a tpm/rpm control)"
  echo ""
   echo "general_settings:"
   echo "  database_connection_pool_limit: 10"
   echo "  database_connection_timeout: 60"
   echo "  allow_client_side_credentials: true"
   echo "  disable_env_credential_login: true # UI sign-in via DB-backed admin account only; master key cannot sign in to the UI"
   echo "  trusted_proxy_ranges: [] # direct connections (localhost-bound): activates the per-source failed-login limiter; [] is the documented value — do NOT set [\"127.0.0.1/32\"] (that would trust X-Forwarded-For)"
   echo "  background_health_checks: true # periodically health-check all deployments"
   echo "  health_check_interval: 300 # seconds between background health checks"
   echo "  # ── Data lifecycle (1d review) ──"
   echo "  # Keep error noise out of the DB (prod.md): LLM exceptions and pre-routing"
   echo "  # rejections go to container logs / Prometheus instead of bloat-prone rows"
   echo "  disable_error_logs: True"
   echo "  disable_pre_routing_error_logs: True"
   echo "  # Slim new spend-log rows: model_map_information is the deployment map"
   echo "  # copied into every row's metadata (~9.6 KB each — the 2.6 GB driver)"
   echo "  spend_logs_metadata_fields:"
   echo "    exclude: [model_map_information]"
   echo "  # Retention (opt-in cleanup job — without these, nothing is ever deleted)"
   echo "  maximum_spend_logs_retention_period: \"30d\""
   echo "  maximum_spend_logs_cleanup_cron: \"0 4 * * *\" # 04:00 UTC daily (cron day names: sun=0 is NOT translated — avoided)"
   echo "  maximum_health_check_retention_period: \"7d\" # HealthCheckTable never self-cleans otherwise"

} > "$CONFIG_OUT"

# Fresh clones have no configs/litellm/ — nothing is tracked under it (the
# config is generated, gitignored; the last tracked file, entrypoint.sh, was
# removed in 42f2d56). Without this mkdir the write below fails on a
# first install ("No such file or directory") — found on a real fresh machine.
# Skipped in dry-run (the no-changes contract).
[ "$DRY_RUN" = true ] || mkdir -p "$(dirname "$CONFIG_FILE")"

if [ "$DRY_RUN" = true ]; then
  log_info "Would write configs/litellm/config.yaml ($(wc -l < "$CONFIG_OUT") lines)"
  if [ -f "$CONFIG_FILE" ]; then
    if diff -q "$CONFIG_FILE" "$CONFIG_OUT" &>/dev/null; then
      log_dim "  No changes vs current configs/litellm/config.yaml"
    else
      CHANGED_LINES=$(diff "$CONFIG_FILE" "$CONFIG_OUT" | grep -cE '^[<>]' || true)
      log_dim "  $CHANGED_LINES line(s) differ from current configs/litellm/config.yaml"
    fi
  fi
elif [ -f "$CONFIG_FILE" ] && diff -q "$CONFIG_FILE" "$CONFIG_OUT" &>/dev/null; then
  log_dim "Config unchanged — skipping write"
  # Fix permissions even when content unchanged (a loose umask or external
  # edit may have left config.yaml non-644). 644 — not 600 — because the
  # LiteLLM image (v1.111+) runs as non-root UID 65532 and must read the
  # mounted config; the file holds no secrets (all keys use os.environ/
  # indirection, injected via env_file).
  if [ "$(file_perms "$CONFIG_FILE")" != "644" ]; then
    chmod 644 "$CONFIG_FILE"
    log_ok "Fixed permissions: $CONFIG_FILE (644)"
  fi
  # Record freshness without rewriting content: 01_env rewrites .env on
  # every run, so an untouched mtime would make 05's H5 warn ".env newer
  # than config.yaml" with a remediation (re-run 02) that no longer clears it.
  touch "$CONFIG_FILE"
else
  if [ -f "$CONFIG_FILE" ]; then
    BACKUP=$(backup_with_prune "$CONFIG_FILE")
    if [ -n "$BACKUP" ]; then
      log_info "Backed up existing config to $(basename "$BACKUP")"
    fi
  fi
  cat "$CONFIG_OUT" > "$CONFIG_FILE"
  chmod 644 "$CONFIG_FILE"
  log_ok "Generated: $CONFIG_FILE"
fi
printf "  ${C_DIM}%-18s${C_RESET} %s\n" "Deployments:" "${TOTAL_DEPLOYMENTS} total (${MODEL_COUNT} models × 2 formats × 1 key)"
printf "  ${C_DIM}%-18s${C_RESET} %s\n" "Routing strategy:" "$ROUTING_STRATEGY"
echo ""
log_info "Upstream capacity (per model, account-scoped):"
for model_entry in "${MODELS[@]}"; do
  IFS=':' read -r model_name tpm rpm _ <<< "$model_entry"
  log_dim "  $model_name: $rpm RPM, $tpm TPM — one pool shared by its 2 deployments (OpenAI + Anthropic formats); both formats maxed simultaneously can exceed it (tolerated 429s)"
done

# ── Pre-flight MaaS key validation ──
# Probe the key with a /models request. Failure aborts the install.
# Never log the key value itself — only the env var name and HTTP status.
if [ "$DRY_RUN" != true ]; then
  MAAS_BASE="${HUAWEI_MAAS_API_BASE:-https://api-ap-southeast-1.modelarts-maas.com/openai/v1}"
  MAAS_KEY="${HUAWEI_MAAS_API_KEY:-}"
  if [ -n "$MAAS_KEY" ]; then
    # Probe under a spinner; the probe writes the HTTP code to a temp file so
    # the result survives the spinner's subshell. The ✓/⚠ handling stays below.
    _maas_code_file=$(mktemp)
    _probe_maas_key() {
      local code
      code=$(curl -s -o /dev/null -w "%{http_code}" -m 10 "$MAAS_BASE/models" --config - 2>/dev/null <<CURLCFG
header = "Authorization: Bearer $MAAS_KEY"
CURLCFG
) || code="000"
      printf '%s' "$code" > "$_maas_code_file"
    }
    run_with_spinner "Validating MaaS API key" _probe_maas_key
    HTTP_CODE=$(cat "$_maas_code_file" 2>/dev/null || echo "000")
    [ -n "$HTTP_CODE" ] || HTTP_CODE="000"
    rm -f "$_maas_code_file"
    if [ "$HTTP_CODE" = "200" ]; then
      log_ok "HUAWEI_MAAS_API_KEY valid"
    elif [ "$HTTP_CODE" = "401" ] || [ "$HTTP_CODE" = "403" ]; then
      log_error "MaaS API key rejected (HTTP $HTTP_CODE). Check HUAWEI_MAAS_API_KEY in .env."
      exit 1
    else
      log_warn "MaaS endpoint unreachable (HTTP $HTTP_CODE) — may be transient. Continuing (LiteLLM will retry)."
    fi
  fi
else
  log_dim "Dry-run: skipping MaaS key validation"
fi

# ── Deploy Docker Compose ──
echo ""
if [ "$DRY_RUN" = true ]; then
  log_info "Would pull missing images per-service (db, litellm, prometheus, grafana)"
  log_info "Would run: docker compose up -d"
  exit 0
fi

was_running=$(docker compose -f "$PROJECT_DIR/docker-compose.yml" ps --services --filter "status=running" 2>/dev/null | grep -c litellm || true)
old_litellm_cid="$(docker inspect litellm_proxy --format '{{.Id}}' 2>/dev/null || echo "")"
log_info "Starting Docker Compose (idempotent — no-op if already running)..."
log_info "Images: LiteLLM $(compose_image_tag litellm "$PROJECT_DIR/docker-compose.yml") · PostgreSQL $(compose_image_tag postgres "$PROJECT_DIR/docker-compose.yml") · Prometheus $(compose_image_tag prometheus "$PROJECT_DIR/docker-compose.yml") · Grafana $(compose_image_tag grafana "$PROJECT_DIR/docker-compose.yml")"

# Pull first, per image, with visible progress. `up -d` buries the whole
# pull behind one spinner — on a fresh machine the pull IS the install
# (LiteLLM's image alone is ~1.5 GB, the full set ~2-3 GB), and a silent
# multi-minute spinner reads as stuck. Per-service pulls show which image
# is in flight; already-present images skip with a dim line. Sequential
# on purpose: the visible order (small db first, the big LiteLLM image
# second) is the feedback; total time is bandwidth-bound either way.
image_of_service() {
  awk -v svc="  $1:" '
    $0 == svc { in_svc = 1; next }
    in_svc && /^  [a-zA-Z]/ { exit }
    in_svc && /image:/ { sub(/^[[:space:]]*image:[[:space:]]*/, ""); print; exit }
  ' "$PROJECT_DIR/docker-compose.yml"
}
echo ""
log_info "Pulling images (a first run downloads ~2-3 GB total):"
for _svc in db litellm prometheus grafana; do
  case "$_svc" in
    db)          _label="PostgreSQL" ;;
    litellm)     _label="LiteLLM" ;;
    prometheus)  _label="Prometheus" ;;
    grafana)     _label="Grafana" ;;
  esac
  _img="$(image_of_service "$_svc")"
  if [ -z "$_img" ]; then
    log_warn "  ${_label}: no image line found in docker-compose.yml — up -d will fetch it"
    continue
  fi
  if docker image inspect "$_img" &>/dev/null; then
    log_dim "  ${_label} ${_img##*:} — already present"
  else
    run_with_spinner "Pulling ${_label} ${_img##*:}" docker compose -f "$PROJECT_DIR/docker-compose.yml" pull "$_svc" \
      || { log_error "Failed to pull ${_label} (${_img}) — check the network/registry reachability."; exit 1; }
  fi
done
echo ""

if ! run_with_spinner "Starting containers" docker compose -f "$PROJECT_DIR/docker-compose.yml" up -d; then
  log_error "Docker Compose failed to start."
  exit 1
fi
new_litellm_cid="$(docker inspect litellm_proxy --format '{{.Id}}' 2>/dev/null || echo "")"

# Restart LiteLLM if config changed (bind mount — compose won't auto-restart).
# Skip the restart when `up -d` just recreated the container (image or compose
# change): the recreated container already reads the new config, and an extra
# restart only adds downtime (and can interrupt startup migrations).
if [ "${was_running:-0}" -gt 0 ] && [ -n "${BACKUP:-}" ] && [ -f "$BACKUP" ] && ! diff -q "$BACKUP" "$CONFIG_FILE" &>/dev/null; then
  if [ -n "$old_litellm_cid" ] && [ "$old_litellm_cid" != "$new_litellm_cid" ]; then
    log_info "Config changed — LiteLLM was recreated by compose; new config already loaded"
  else
    log_info "Config changed — restarting LiteLLM to load new config..."
    run_with_spinner "Restarting LiteLLM" docker compose -f "$PROJECT_DIR/docker-compose.yml" restart litellm || log_warn "LiteLLM restart failed — health check will verify"
  fi
fi

# Wait for LiteLLM to become healthy. The 180s budget covers big-version
# upgrades (prisma migrations on an existing volume can outpace a short wait
# on slow disks). Crash-looping and DB-auth failures are detected from the
# container state/logs and fail fast with actionable output instead of
# burning the whole budget.
LITELLM_URL="http://127.0.0.1:4000"
COMPOSE_FILE="$PROJECT_DIR/docker-compose.yml"
print_litellm_logs() {
  log_dim "  Last LiteLLM log lines:"
  docker logs --tail 12 litellm_proxy 2>&1 | while IFS= read -r line; do log_dim "    $line"; done || true
}
# The health poller: probes every 5s within the 180s budget; fails fast
# with a taxonomy (1 = budget exhausted, 2 = crash-loop, 3 = DB-auth) so
# the caller reports the specific, actionable failure. Runs under
# run_with_spinner — the standard progress format (spinner + elapsed,
# "done [Ns]" on completion).
litellm_health_poll() {
  local waited=0 _st _rc
  while [ $waited -lt 180 ]; do
    curl -sf -m 15 "$LITELLM_URL/health/liveliness" &>/dev/null && return 0
    # DB auth failure: the classic update-path desync (DB_PASSWORD no longer
    # matches the volume's first-init password) — waiting longer cannot help.
    # NOTE: no grep -q here — -q exits on first match, docker logs takes
    # SIGPIPE (141), and pipefail turns a MATCHED pattern into rc!=0.
    if docker logs --since 2m litellm_proxy 2>&1 | grep 'password authentication failed' &>/dev/null; then
      return 3
    fi
    # Crash-loop: a container that keeps restarting will never become healthy.
    _st="$(docker inspect litellm_proxy --format '{{.State.Status}}' 2>/dev/null || echo "")"
    _rc="$(docker inspect litellm_proxy --format '{{.RestartCount}}' 2>/dev/null || echo 0)"
    if [ "$_st" = "restarting" ] || [ "${_rc:-0}" -ge 2 ]; then
      return 2
    fi
    sleep 5
    waited=$((waited + 5))
  done
  return 1
}
if curl -sf -m 15 "$LITELLM_URL/health/liveliness" &>/dev/null; then
  log_ok "LiteLLM already healthy."
else
  run_with_spinner "Waiting for LiteLLM to become healthy (up to 180s)" litellm_health_poll && _health_rc=0 || _health_rc=$?
  case "$_health_rc" in
    0)
      log_dim "  (docker ps health badge may lag up to ~70s — start_period 40s + interval 30s; the HTTP check above is authoritative)"
      ;;
    3)
      log_error "LiteLLM cannot authenticate to PostgreSQL: 'password authentication failed'."
      log_dim "  DB_PASSWORD in .env does not match the postgres volume litellm_postgres_data"
      log_dim "  (the volume keeps the password it was FIRST initialized with)."
      log_dim "  Recovery (no data loss) — align the database with the current .env value:"
      log_dim "    docker exec litellm_pg_db psql -U llmproxy -d litellm -c \"ALTER USER llmproxy WITH PASSWORD '<DB_PASSWORD from .env>';\""
      log_dim "  Or restore DB_PASSWORD from the .env used when the volume was created,"
      log_dim "  or re-initialize the volume (loses virtual keys and usage history):"
      log_dim "    docker compose down && docker volume rm litellm_postgres_data"
      print_litellm_logs
      exit 1
      ;;
    2)
      log_error "LiteLLM container is crash-looping (restarting repeatedly)."
      print_litellm_logs
      log_dim "  Full logs: docker compose -f $COMPOSE_FILE logs litellm"
      exit 1
      ;;
    *)
      log_error "LiteLLM did not become healthy within 180s."
      log_dim "  A big-version upgrade can run long migrations — check whether it is still progressing:"
      log_dim "    docker compose -f $COMPOSE_FILE logs -f litellm"
      print_litellm_logs
      exit 1
      ;;
  esac
fi
