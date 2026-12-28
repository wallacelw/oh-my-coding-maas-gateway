#!/usr/bin/env bash
set -euo pipefail

# ─── 05_validate.sh — Validation (pipeline step 05, core) ─────────────────────
#
# Domain:        End-to-end validation
# Order:         05 (last — checks everything installed)
# Optional:      no (core, always runs; scoped via --skip-*)
# Description:   Validate all installed components: .env completeness, Docker
#                services, LiteLLM health + config, observability (Prometheus +
#                Grafana), and each coding tool (opencode, Codex, Claude Code,
#                Pi) plus the agent tool bundles (companion skill, REA, drawio).
#                Sections are skipped via --skip-* or selected via --xxx-only.
# Inputs:        .env, running Docker Compose stack, tool config files
# Outputs:       pass/fail/warn counts to stdout; exit 0 on pass, 1 on fail
# Standalone:    yes — ./scripts/05_validate.sh
#
# Usage:
#   ./05_validate.sh                       # full validation
#   ./05_validate.sh --dry-run             # structure checks only (no network)
#   ./05_validate.sh --litellm-only        # only LiteLLM proxy checks
#   ./05_validate.sh --skip-opencode       # LiteLLM + Codex + Claude Code + Pi
#   ./05_validate.sh --skip-bundles        # skip the agent tool bundles section
# ──────────────────────────────────────────────────────────────────────────────

PASS=0
FAIL=0
WARN=0
DRY_RUN=false
LITELLM_ONLY=false
OPENCODE_ONLY=false
CODEX_ONLY=false
CLAUDE_CODE_ONLY=false
PI_ONLY=false
SKIP_OPENCODE=false
SKIP_CODEX=false
SKIP_CLAUDE_CODE=false
SKIP_PI=false
SKIP_BUNDLES=false
LITELLM_URL="http://127.0.0.1:4000"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

source "$SCRIPT_DIR/helpers/prereqs.sh"
source "$SCRIPT_DIR/helpers/common.sh"
source "$SCRIPT_DIR/helpers/models.sh"
source "$SCRIPT_DIR/helpers/versions.sh"
source "$SCRIPT_DIR/helpers/mcp.sh"
source "$SCRIPT_DIR/helpers/skills.sh"

for arg in "$@"; do
  case "$arg" in
    --dry-run)          DRY_RUN=true ;;
    --litellm-only)     LITELLM_ONLY=true ;;
    --opencode-only)    OPENCODE_ONLY=true ;;
    --codex-only)       CODEX_ONLY=true ;;
    --claude-code-only) CLAUDE_CODE_ONLY=true ;;
    --skip-opencode)    SKIP_OPENCODE=true ;;
    --skip-codex)       SKIP_CODEX=true ;;
    --skip-claude-code) SKIP_CLAUDE_CODE=true ;;
    --skip-pi)          SKIP_PI=true ;;
    --skip-bundles)     SKIP_BUNDLES=true ;;
    --pi-only)          PI_ONLY=true ;;
    *)                  log_error "Unknown flag: $arg"; exit 1 ;;
  esac
done

# ── Prerequisites ──
# Dry-run only prints what would be checked — it needs no curl/jq installed
# (mirrors the 02/03x dry-run contract).
if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping prerequisite installs"
else
  prereq_ensure_apt "curl" curl curl "curl is needed for API smoke tests"
  prereq_ensure_apt "jq"   jq   jq   "jq is needed to parse validation JSON responses"
fi

# ── Mode exclusivity (only for --xxx-only flags) ──
MODE_COUNT=0
[ "$LITELLM_ONLY" = true ] && MODE_COUNT=$((MODE_COUNT + 1))
[ "$OPENCODE_ONLY" = true ] && MODE_COUNT=$((MODE_COUNT + 1))
[ "$CODEX_ONLY" = true ] && MODE_COUNT=$((MODE_COUNT + 1))
[ "$CLAUDE_CODE_ONLY" = true ] && MODE_COUNT=$((MODE_COUNT + 1))
[ "$PI_ONLY" = true ] && MODE_COUNT=$((MODE_COUNT + 1))
if [ "$MODE_COUNT" -gt 1 ]; then
  log_error "--litellm-only, --opencode-only, --codex-only, --claude-code-only, and --pi-only are mutually exclusive."
  exit 1
fi

# ── Derive which sections to run ──
RUN_LITELLM=true
RUN_OPENCODE=true
RUN_CODEX=true
RUN_CLAUDE_CODE=true
RUN_PI=true
RUN_OBSERVABILITY=true
RUN_BUNDLES=true
if [ "$LITELLM_ONLY" = true ]; then
  RUN_OPENCODE=false; RUN_CODEX=false; RUN_CLAUDE_CODE=false; RUN_PI=false; RUN_OBSERVABILITY=false; RUN_BUNDLES=false
elif [ "$OPENCODE_ONLY" = true ]; then
  RUN_CODEX=false; RUN_CLAUDE_CODE=false; RUN_PI=false; RUN_OBSERVABILITY=false; RUN_BUNDLES=false
elif [ "$CODEX_ONLY" = true ]; then
  RUN_OPENCODE=false; RUN_CLAUDE_CODE=false; RUN_PI=false; RUN_OBSERVABILITY=false; RUN_BUNDLES=false
elif [ "$CLAUDE_CODE_ONLY" = true ]; then
  RUN_OPENCODE=false; RUN_CODEX=false; RUN_PI=false; RUN_OBSERVABILITY=false; RUN_BUNDLES=false
elif [ "$PI_ONLY" = true ]; then
  RUN_OPENCODE=false; RUN_CODEX=false; RUN_CLAUDE_CODE=false; RUN_OBSERVABILITY=false; RUN_BUNDLES=false
fi
[ "$SKIP_OPENCODE" = true ] && RUN_OPENCODE=false
[ "$SKIP_CODEX" = true ] && RUN_CODEX=false
[ "$SKIP_CLAUDE_CODE" = true ] && RUN_CLAUDE_CODE=false
[ "$SKIP_PI" = true ] && RUN_PI=false
[ "$SKIP_BUNDLES" = true ] && RUN_BUNDLES=false

# ── Validation output helpers ──
pass() { PASS=$((PASS + 1)); log_ok "$1"; }
fail() { FAIL=$((FAIL + 1)); log_error "$1"; }
warn() { WARN=$((WARN + 1)); log_warn "$1"; }
skip() { log_dim "$1 (skipped)"; }
# Record N failed checks at once (for skipped sub-checks when config is missing)
fail_n() { local n="$1"; shift; FAIL=$((FAIL + n)); log_error "$*"; }

# jq check: exit-code-only by design. stdout is suppressed so matched
# values (which can include apiKey fields) never leak into logs.
jqc() { printf '%s' "$1" | jq -e "$2" >/dev/null 2>&1; }

# Print one deployment block from the LiteLLM config: from the
# "- model_name: <name>" line up to (not including) the next
# "- model_name:" line or EOF. Block-scoped by construction — a growing
# deployment block can never silently leak a check into the next block
# (the fixed-distance grep -A 20 checks this replaces could).
# Usage: deployment_block <config_file> <model_name>
deployment_block() {
  local config="$1" name="$2"
  awk -v m="model_name: ${name}$" '
    BEGIN { gsub(/\./, "\\.", m) }
    $0 ~ "^[[:space:]]*- " m { found = 1; next }
    found && /^[[:space:]]*- model_name:/ { exit }
    found && /^[^[:space:]-]/ { exit }
    found { print }
  ' "$config" 2>/dev/null
}

# Check multiple jq expressions against a config (args: config desc expr desc expr ...)
check_jq() {
  local config="$1"; shift
  while [ $# -gt 0 ]; do
    local desc="$1" expr="$2"; shift 2
    if jqc "$config" "$expr"; then pass "$desc"; else fail "$desc"; fi
  done
}

# Verify a config file is mode 600 — pass on match, warn otherwise.
# Usage: check_perms_600 <label> <file>
check_perms_600() {
  local label="$1" file="$2" perms
  perms=$(file_perms "$file")
  if [ "$perms" = "600" ]; then
    pass "$label permissions 600"
  else
    warn "$label permissions $perms (expected 600)"
  fi
}

# Check a coding-tool binary is on PATH — pass with its version, fail with a
# per-tool install hint. Usage: check_binary_installed <tool>
check_binary_installed() {
  local tool="$1" hint
  case "$tool" in
    opencode) hint="curl -fsSL https://opencode.ai/v2/install | bash" ;;
    codex)    hint="npm install -g @openai/codex" ;;
    claude)   hint="npm install -g @anthropic-ai/claude-code" ;;
    pi)       hint="./scripts/03d_pi.sh or curl -fsSL https://pi.dev/install.sh | sh" ;;
    *)        hint="install $tool" ;;
  esac
  if command -v "$tool" &>/dev/null; then
    pass "$tool installed: $("$tool" --version 2>/dev/null || echo 'unknown')"
  else
    fail "$tool not found — run: $hint"
  fi
}

# ── Load .env if present ──
source_env "$PROJECT_DIR"

log_step "oh-my-coding-maas-gateway — Validation"
if [ "$DRY_RUN" = true ]; then
  log_warn "DRY RUN — no changes will be made"
fi

# ════════════════════════════════════════════════════════════════════════════
# SECTION A: LiteLLM Proxy Validation
# ════════════════════════════════════════════════════════════════════════════
if [ "$RUN_LITELLM" = true ]; then
  log_step "A. LiteLLM Proxy"

  echo ""
  log_info "A0. Model catalog validation"
  if validate_catalog 2>&1 | sed 's/^/  /'; then
    pass "Model catalog cross-validation passed"
  else
    fail "Model catalog cross-validation failed (see details above)"
  fi

  echo ""
  log_info "A1. .env completeness and permissions"
  if [ -f "$PROJECT_DIR/.env" ]; then
    pass ".env exists"
    # Kept inline (not check_perms_600): wording differs ("are 0600" vs "permissions 600").
    PERMS=$(file_perms "$PROJECT_DIR/.env")
    if [ "$PERMS" = "600" ]; then
      pass ".env permissions are 0600"
    else
      warn ".env permissions are $PERMS (expected 0600)"
    fi
    for VAR in LITELLM_MASTER_KEY LITELLM_SALT_KEY DB_PASSWORD HUAWEI_MAAS_API_KEY; do
      VAL="${!VAR:-}"
      if [ -z "$VAL" ] || echo "$VAL" | grep -qi 'change-me\|replace\|xxx'; then
        fail "$VAR is not set or still has a placeholder value"
      else
        pass "$VAR is set (len=${#VAL})"
      fi
    done

    # C1: BIND_ADDRESS exposure check
    BIND_ADDR="${BIND_ADDRESS:-127.0.0.1}"
    if [ "$BIND_ADDR" = "127.0.0.1" ]; then
      pass "BIND_ADDRESS=127.0.0.1 (localhost-only, secure)"
    elif [ "$BIND_ADDR" = "0.0.0.0" ]; then
      warn "BIND_ADDRESS=0.0.0.0 — all services exposed to all network interfaces"
      log_dim "  LiteLLM /metrics is unauthenticated; ensure firewall rules"
    else
      warn "BIND_ADDRESS=$BIND_ADDR — non-default bind address"
    fi

    # C2: Git hooks installed
    if [ -d "$PROJECT_DIR/.git" ]; then
      HOOKS_PATH=$(git -C "$PROJECT_DIR" config --local core.hooksPath 2>/dev/null || true)
      if [ "$HOOKS_PATH" = ".githooks" ]; then
        pass "Git hooks configured (pre-commit blocks .env and config.yaml)"
      else
        fail "Git hooks not configured — .env could be accidentally committed"
        log_dim "  Fix: git config core.hooksPath .githooks"
      fi
    fi

    # H2: Legacy multi-key vars must be gone (single-key topology since the
    # 1a review; stale vars are ignored — re-run 01_env.sh to clean .env)
    LEGACY_KEY_VARS=$(grep -cE '^HUAWEI_MAAS_API_KEY_(COUNT|[0-9]+)=' "$PROJECT_DIR/.env" 2>/dev/null || true); LEGACY_KEY_VARS=${LEGACY_KEY_VARS:-0}
    if [ "$LEGACY_KEY_VARS" -eq 0 ]; then
      pass "No legacy multi-key vars in .env"
    else
      warn "Legacy multi-key vars present in .env ($LEGACY_KEY_VARS line(s)) — ignored; re-run scripts/01_env.sh to clean"
    fi

    # H2b: Endpoint base vars present (referenced via os.environ/ in config.yaml;
    # an unset var deploys deployments with an empty base)
    for base_var in HUAWEI_MAAS_API_BASE HUAWEI_MAAS_ANTHROPIC_API_BASE; do
      VAL="${!base_var:-}"
      if [ -z "$VAL" ]; then
        fail "$base_var is not set in .env (referenced by config.yaml)"
      else
        pass "$base_var is set"
      fi
    done

    # L3: LITELLM_SALT_KEY strength
    if [ -n "${LITELLM_SALT_KEY:-}" ]; then
      if [ ${#LITELLM_SALT_KEY} -ge 32 ]; then
        pass "LITELLM_SALT_KEY strength OK (len=${#LITELLM_SALT_KEY})"
      else
        warn "LITELLM_SALT_KEY is short (${#LITELLM_SALT_KEY} chars, recommend 32+)"
      fi
    fi
  else
    fail ".env not found"
  fi

  echo ""
  log_info "A2. Docker services"
  if [ "$DRY_RUN" = true ]; then
    skip "Docker service health"
  else
    RUNNING=$(docker compose -f "$PROJECT_DIR/docker-compose.yml" ps --services --filter "status=running" 2>/dev/null | wc -l || true)
    if [ "$RUNNING" -ge 4 ]; then
      pass "$RUNNING services running"
    else
      fail "Only $RUNNING services running (expected 4: litellm, db, prometheus, grafana)"
    fi

    # Container health status (not just running)
    for container in litellm_proxy litellm_pg_db litellm_prometheus litellm_grafana; do
      HEALTH=$(docker inspect --format='{{.State.Health.Status}}' "$container" 2>/dev/null || echo "missing")
      case "$HEALTH" in
        healthy)   pass "$container: healthy" ;;
        unhealthy) fail "$container: unhealthy (run: docker logs $container)" ;;
        starting)  warn "$container: still starting" ;;
        *)         warn "$container: no healthcheck ($HEALTH)" ;;
      esac
    done

    # L1: Docker Compose file validity
    if docker compose -f "$PROJECT_DIR/docker-compose.yml" config --quiet 2>/dev/null; then
      pass "docker-compose.yml is valid"
    else
      fail "docker-compose.yml is invalid (run: docker compose config)"
    fi

    # L2: Container restart policy
    for container in litellm_proxy litellm_pg_db litellm_prometheus litellm_grafana; do
      RESTART=$(docker inspect --format='{{.HostConfig.RestartPolicy.Name}}' "$container" 2>/dev/null || true)
      if [ "$RESTART" = "unless-stopped" ]; then
        pass "$container: restart=unless-stopped"
      else
        warn "$container: restart=$RESTART (expected unless-stopped)"
      fi
    done

    # M2: Container security hardening applied
    for container in litellm_proxy litellm_pg_db litellm_prometheus litellm_grafana; do
      SEC_OPT=$(docker inspect --format='{{.HostConfig.SecurityOpt}}' "$container" 2>/dev/null || true)
      if echo "$SEC_OPT" | grep -q 'no-new-privileges:true'; then
        pass "$container: no-new-privileges applied"
      else
        warn "$container: no-new-privileges not applied"
      fi
      CAP_DROP=$(docker inspect --format='{{.HostConfig.CapDrop}}' "$container" 2>/dev/null || true)
      if echo "$CAP_DROP" | grep -q 'ALL'; then
        pass "$container: cap_drop=ALL applied"
      else
        warn "$container: cap_drop=ALL not applied"
      fi
    done
  fi

  echo ""
  log_info "A3. LiteLLM health"
  if [ "$DRY_RUN" = true ]; then
    skip "LiteLLM liveness probe"
    skip "LiteLLM per-model health"
  else
    LIVENESS=$(curl -s --connect-timeout 5 --max-time 10 -w '%{http_code}' "$LITELLM_URL/health/liveliness" 2>/dev/null || true)
    LIVENESS_CODE="${LIVENESS: -3}"
    if [ "$LIVENESS_CODE" = "200" ]; then
      pass "LiteLLM liveness probe returned 200"
    else
      fail "LiteLLM liveness probe returned $LIVENESS_CODE"
    fi

    if [ -n "${LITELLM_MASTER_KEY:-}" ]; then
      HEALTH_RAW=$(curl -s --connect-timeout 10 --max-time 15 -w '\n%{http_code}' "$LITELLM_URL/health" --config - 2>/dev/null <<CURLCFG || true
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
)
      HEALTH_CODE=$(echo "$HEALTH_RAW" | tail -n 1)
      if [ "$HEALTH_CODE" != "200" ]; then
        fail "Per-model health endpoint returned HTTP $HEALTH_CODE (expected 200) — check LITELLM_MASTER_KEY and the litellm_proxy logs"
        log_dim "  /health response head: $(echo "$HEALTH_RAW" | head -c 120 | tr '\n' ' ')"
      else
        HEALTH_RESP=$(echo "$HEALTH_RAW" | sed '$d')
        # Classify each unhealthy entry: content-moderation (known LiteLLM
        # probe shape), the claude-* passthrough 404s (LiteLLM probes every
        # deployment with chat-completions, which MaaS's anthropic endpoint
        # does not serve — a 404 APIG.0101 on a custom_openai/* model is the
        # known structural shape; the /v1/messages path itself is positively
        # smoke-tested in A5b), or a real error.
        HEALTH_ANALYSIS=$(echo "$HEALTH_RESP" | jq -r '
          if (type == "object" and has("unhealthy_endpoints")) then
            [ .unhealthy_endpoints[] |
                ((.error // "") | tostring) as $err |
                ((.model // "") | tostring) as $model |
                (if ($err | contains("sensitive information")) then "moderation"
                 elif ($model | startswith("custom_openai/")) and ($err | contains("Error code: 404")) and ($err | contains("APIG.0101")) then "passthrough"
                 else "other" end)
            ] as $c |
            ($c | map(select(. == "moderation")) | length) as $m |
            ($c | map(select(. == "passthrough")) | length) as $p |
            ($c | map(select(. == "other")) | length) as $o |
            "\($m) \($p) \($o) \($c | length)"
          else
            halt_error(1)
          end' 2>/dev/null || echo "PARSE_FAIL")
        if [ -z "${HEALTH_ANALYSIS:-}" ] || [ "$HEALTH_ANALYSIS" = "PARSE_FAIL" ]; then
          warn "Per-model health unparseable (/health returned no usable JSON within 15s) — may be transient, re-run to confirm"
          log_dim "  /health response head: $(echo "$HEALTH_RESP" | head -c 120 | tr '\n' ' ')"
        else
          MODERATION_COUNT=$(echo "$HEALTH_ANALYSIS" | cut -d' ' -f1)
          PASSTHROUGH_404_COUNT=$(echo "$HEALTH_ANALYSIS" | cut -d' ' -f2)
          OTHER_FAIL_COUNT=$(echo "$HEALTH_ANALYSIS" | cut -d' ' -f3)
          UNHEALTHY_COUNT=$(echo "$HEALTH_ANALYSIS" | cut -d' ' -f4)
          if [ "$UNHEALTHY_COUNT" = "0" ]; then
            pass "All deployments healthy (unhealthy_count=0)"
          elif [ "$OTHER_FAIL_COUNT" = "0" ]; then
            pass "All deployments reachable — $MODERATION_COUNT content-moderation, $PASSTHROUGH_404_COUNT passthrough-probe 404s (known probe shapes, not real failures)"
          else
            warn "unhealthy_count=$UNHEALTHY_COUNT ($OTHER_FAIL_COUNT real errors, $MODERATION_COUNT content-moderation, $PASSTHROUGH_404_COUNT passthrough-probe 404s) — may be transient, re-run to confirm"
          fi
        fi
      fi
    else
      skip "Per-model health (LITELLM_MASTER_KEY not set)"
    fi
  fi

  echo ""
  log_info "A4. Config validation"
  CONFIG_FILE="$PROJECT_DIR/configs/litellm/config.yaml"
  if [ -f "$CONFIG_FILE" ]; then
    pass "litellm_config.yaml exists (generated)"
    DEPLOYMENT_COUNT=$(grep -c '^[[:space:]]*- model_name:' "$CONFIG_FILE" 2>/dev/null || true); DEPLOYMENT_COUNT=${DEPLOYMENT_COUNT:-0}
    EXPECTED_DEPLOYMENTS=$((MODEL_COUNT * 2))
    if [ "$DEPLOYMENT_COUNT" = "$EXPECTED_DEPLOYMENTS" ]; then
      pass "Deployment count: $DEPLOYMENT_COUNT ($MODEL_COUNT models × 2 formats)"
    else
      warn "Deployment count: $DEPLOYMENT_COUNT (expected $EXPECTED_DEPLOYMENTS = $MODEL_COUNT models × 2 formats)"
    fi

    # H5: Config freshness (.env vs config.yaml)
    ENV_MTIME=$(stat -c '%Y' "$PROJECT_DIR/.env" 2>/dev/null || echo 0)
    CFG_MTIME=$(stat -c '%Y' "$CONFIG_FILE" 2>/dev/null || echo 0)
    if [ "$ENV_MTIME" -gt "$CFG_MTIME" ]; then
      warn ".env is newer than config.yaml — config may be stale"
      log_dim "  Fix: ./scripts/02_litellm.sh (regenerates config from current .env)"
    else
      pass "config.yaml is up to date (newer than .env)"
    fi

    # M3: Router settings in config
    if grep -q 'routing_strategy:' "$CONFIG_FILE" 2>/dev/null; then
      STRAT=$(grep -oE 'routing_strategy: [a-z0-9-]+' "$CONFIG_FILE" 2>/dev/null | head -1 | sed 's/routing_strategy: //')
      pass "Router: routing_strategy configured ($STRAT)"
    else
      warn "Router: routing_strategy not set in config"
    fi
    if grep -q 'enable_pre_call_checks: true' "$CONFIG_FILE" 2>/dev/null; then
      pass "Router: pre-call context-window filtering enabled"
    else
      warn "Router: enable_pre_call_checks missing — oversized prompts go upstream instead of failing fast"
    fi
    # trusted_proxy_ranges: activates the per-source failed-login limiter
    # ([] = direct connections, the documented value for this deployment)
    if grep -q 'trusted_proxy_ranges: \[\]' "$CONFIG_FILE" 2>/dev/null; then
      pass "Security: trusted_proxy_ranges [] set (per-source login limiter active)"
    else
      warn "Security: trusted_proxy_ranges not set to [] — per-source failed-login limiter inactive (startup warning)"
    fi
    # Rate-limit allowed_fails_policy must be ABSENT: with one deployment per
    # model_name, any RateLimitErrorAllowedFails value bypasses LiteLLM's
    # lone-deployment protection and converts upstream 429 bursts into
    # cooldown outages of the only deployment (1b review, empirically shown).
    if grep -q 'RateLimitErrorAllowedFails' "$CONFIG_FILE" 2>/dev/null; then
      fail "Router: rate-limit allowed_fails_policy present — bypasses the lone-deployment protection (429s would bench the only deployment)"
      log_dim "  Fix: ./scripts/02_litellm.sh (regenerate config)"
    else
      pass "Router: no rate-limit allowed_fails_policy (lone-deployment protection active)"
    fi
    if grep -q 'callbacks:' "$CONFIG_FILE" 2>/dev/null && grep -q 'prometheus' "$CONFIG_FILE" 2>/dev/null; then
      pass "LiteLLM: prometheus callback configured"
    else
      fail "LiteLLM: prometheus callback missing (metrics won't be emitted)"
    fi

    # ── P4: catalog-derived feature coverage ──
    # Catalog-derived counts (from helpers/models.sh). OpenAI-format
    # deployments use the native huawei_maas/<model> provider (cost map
    # supplies pricing/metadata — no model_info emitted); only the
    # Anthropic-format (claude-*) passthrough deployments carry model_info,
    # so every model_info-derived count is × 1 format (1 deployment per model
    # per format — single key). EXCEPTION: COST_MAP_PENDING_MODELS — the
    # installed LiteLLM's cost map lacks their huawei_maas row, so their
    # OpenAI deployment carries a full model_info too (02 emits it); every
    # count below adds the pending side.
    OFF_PEAK_COUNT=${#OFF_PEAK_PRICING[@]}
    REASONING_COUNT=${#REASONING_MODELS[@]}
    VISION_COUNT=${#VISION_MODELS[@]}
    PENDING_COUNT=${#COST_MAP_PENDING_MODELS[@]}
    PENDING_OFF_PEAK_COUNT=0
    PENDING_REASONING_COUNT=0
    PENDING_VISION_COUNT=0
    for _pm in "${COST_MAP_PENDING_MODELS[@]}"; do
      if get_off_peak_pricing "$_pm" >/dev/null 2>&1; then PENDING_OFF_PEAK_COUNT=$((PENDING_OFF_PEAK_COUNT + 1)); fi
      if supports_reasoning "$_pm"; then PENDING_REASONING_COUNT=$((PENDING_REASONING_COUNT + 1)); fi
      if supports_vision "$_pm"; then PENDING_VISION_COUNT=$((PENDING_VISION_COUNT + 1)); fi
    done

    # Native upstream wiring: MODEL_COUNT models on the OpenAI format
    HUAWEI_MAAS_UPSTREAMS=$(grep -c 'model: huawei_maas/' "$CONFIG_FILE" 2>/dev/null || true); HUAWEI_MAAS_UPSTREAMS=${HUAWEI_MAAS_UPSTREAMS:-0}
    EXPECTED_NATIVE=$MODEL_COUNT
    if [ "$HUAWEI_MAAS_UPSTREAMS" = "$EXPECTED_NATIVE" ]; then
      pass "Native huawei_maas upstreams: $HUAWEI_MAAS_UPSTREAMS (expected $EXPECTED_NATIVE)"
    else
      fail "Native huawei_maas upstreams: $HUAWEI_MAAS_UPSTREAMS (expected $EXPECTED_NATIVE)"
    fi

    # Manual model_info exists on the Anthropic passthrough deployments +
    # the pending-cost-map models' OpenAI deployments
    # (max_input_tokens is a model_info-only field — the off-peak blocks share
    # the cost-field names, so those would double-count)
    MANUAL_COSTS=$(grep -c 'max_input_tokens:' "$CONFIG_FILE" 2>/dev/null || true); MANUAL_COSTS=${MANUAL_COSTS:-0}
    EXPECTED_MANUAL=$((MODEL_COUNT + PENDING_COUNT))
    if [ "$MANUAL_COSTS" = "$EXPECTED_MANUAL" ]; then
      pass "Manual model_info count: $MANUAL_COSTS (expected $EXPECTED_MANUAL — $MODEL_COUNT Anthropic + $PENDING_COUNT pending-cost-map)"
    else
      fail "Manual model_info count: $MANUAL_COSTS (expected $EXPECTED_MANUAL — $MODEL_COUNT Anthropic + $PENDING_COUNT pending-cost-map)"
    fi

    # Off-peak pricing: OFF_PEAK_COUNT models × 1 format (Anthropic)
    # + PENDING_OFF_PEAK_COUNT pending models × their OpenAI block
    OFF_PEAK_BLOCKS=$(grep -c 'off_peak_pricing:' "$CONFIG_FILE" 2>/dev/null || true); OFF_PEAK_BLOCKS=${OFF_PEAK_BLOCKS:-0}
    EXPECTED_OFF_PEAK=$((OFF_PEAK_COUNT + PENDING_OFF_PEAK_COUNT))
    if [ "$OFF_PEAK_BLOCKS" = "$EXPECTED_OFF_PEAK" ]; then
      pass "Off-peak pricing blocks present (expected $EXPECTED_OFF_PEAK)"
    else
      fail "Off-peak pricing blocks: $OFF_PEAK_BLOCKS (expected $EXPECTED_OFF_PEAK)"
    fi

    # Capability flag counts: MODEL_COUNT models × 1 format (Anthropic)
    # + PENDING_COUNT pending models × their OpenAI block
    EXPECTED_CAP=$((MODEL_COUNT + PENDING_COUNT))
    for flag in 'mode: chat' 'supports_function_calling: true' 'description:' 'organization: Huawei Cloud'; do
      FLAG_COUNT=$(grep -c "$flag" "$CONFIG_FILE" 2>/dev/null || true); FLAG_COUNT=${FLAG_COUNT:-0}
      if [ "$FLAG_COUNT" = "$EXPECTED_CAP" ]; then
        pass "Capability flag '$flag' count: $FLAG_COUNT (expected $EXPECTED_CAP)"
      else
        fail "Capability flag '$flag' count: $FLAG_COUNT (expected $EXPECTED_CAP)"
      fi
    done

    # supports_reasoning: REASONING_COUNT models × 1 format = true
    # + PENDING_REASONING_COUNT pending models × their OpenAI block
    # Remaining models × 1 format (+ pending non-reasoning) = false
    REASONING_TRUE_COUNT=$(grep -c 'supports_reasoning: true' "$CONFIG_FILE" 2>/dev/null || true); REASONING_TRUE_COUNT=${REASONING_TRUE_COUNT:-0}
    EXPECTED_REASONING_TRUE=$((REASONING_COUNT + PENDING_REASONING_COUNT))
    if [ "$REASONING_TRUE_COUNT" = "$EXPECTED_REASONING_TRUE" ]; then
      pass "supports_reasoning: true count: $REASONING_TRUE_COUNT (expected $EXPECTED_REASONING_TRUE)"
    else
      fail "supports_reasoning: true count: $REASONING_TRUE_COUNT (expected $EXPECTED_REASONING_TRUE)"
    fi
    REASONING_FALSE_COUNT=$(grep -c 'supports_reasoning: false' "$CONFIG_FILE" 2>/dev/null || true); REASONING_FALSE_COUNT=${REASONING_FALSE_COUNT:-0}
    EXPECTED_REASONING_FALSE=$((MODEL_COUNT - REASONING_COUNT + PENDING_COUNT - PENDING_REASONING_COUNT))
    if [ "$REASONING_FALSE_COUNT" = "$EXPECTED_REASONING_FALSE" ]; then
      pass "supports_reasoning: false count: $REASONING_FALSE_COUNT (expected $EXPECTED_REASONING_FALSE)"
    else
      fail "supports_reasoning: false count: $REASONING_FALSE_COUNT (expected $EXPECTED_REASONING_FALSE)"
    fi

    # supports_vision: VISION_COUNT models × 1 format = true
    # + PENDING_VISION_COUNT pending models × their OpenAI block
    # Remaining models × 1 format (+ pending non-vision) = false
    VISION_TRUE_COUNT=$(grep -c 'supports_vision: true' "$CONFIG_FILE" 2>/dev/null || true); VISION_TRUE_COUNT=${VISION_TRUE_COUNT:-0}
    EXPECTED_VISION_TRUE=$((VISION_COUNT + PENDING_VISION_COUNT))
    if [ "$VISION_TRUE_COUNT" = "$EXPECTED_VISION_TRUE" ]; then
      pass "supports_vision: true count: $VISION_TRUE_COUNT (expected $EXPECTED_VISION_TRUE)"
    else
      fail "supports_vision: true count: $VISION_TRUE_COUNT (expected $EXPECTED_VISION_TRUE)"
    fi
    VISION_FALSE_COUNT=$(grep -c 'supports_vision: false' "$CONFIG_FILE" 2>/dev/null || true); VISION_FALSE_COUNT=${VISION_FALSE_COUNT:-0}
    EXPECTED_VISION_FALSE=$((MODEL_COUNT - VISION_COUNT + PENDING_COUNT - PENDING_VISION_COUNT))
    if [ "$VISION_FALSE_COUNT" = "$EXPECTED_VISION_FALSE" ]; then
      pass "supports_vision: false count: $VISION_FALSE_COUNT (expected $EXPECTED_VISION_FALSE)"
    else
      fail "supports_vision: false count: $VISION_FALSE_COUNT (expected $EXPECTED_VISION_FALSE)"
    fi

    # Off-peak pricing only on OFF_PEAK_PRICING models.
    # Verify each expected model has at least one off_peak_pricing block.
    # The Anthropic deployments always carry the manual block (claude-* names
    # are custom, so they need it); pending-cost-map models carry it on their
    # OpenAI deployment too (the installed cost map cannot supply it).
    # Block-scoped via deployment_block (the claude-<model> deployment is
    # where the block lives by design).
    for off_peak_entry in "${OFF_PEAK_PRICING[@]}"; do
      off_peak_model="${off_peak_entry%%|*}"
      OFF_PEAK_FOR_MODEL=$(deployment_block "$CONFIG_FILE" "claude-$off_peak_model" | grep -c 'off_peak_pricing:' || true); OFF_PEAK_FOR_MODEL=${OFF_PEAK_FOR_MODEL:-0}
      EXPECTED_PER_MODEL=1
      if [ "$OFF_PEAK_FOR_MODEL" -ge "$EXPECTED_PER_MODEL" ]; then
        pass "Off-peak pricing present for $off_peak_model ($OFF_PEAK_FOR_MODEL blocks)"
      else
        fail "Off-peak pricing missing for $off_peak_model ($OFF_PEAK_FOR_MODEL blocks, expected ≥ $EXPECTED_PER_MODEL)"
      fi
      # Pending-cost-map models: the OpenAI deployment must carry it as well
      # (no cost-map row to supply it — the emitted block is the only source)
      if is_cost_map_pending "$off_peak_model"; then
        OP_OPENAI=$(deployment_block "$CONFIG_FILE" "$off_peak_model" | grep -c 'off_peak_pricing:' || true); OP_OPENAI=${OP_OPENAI:-0}
        if [ "$OP_OPENAI" -ge 1 ]; then
          pass "Off-peak pricing present on $off_peak_model's OpenAI deployment ($OP_OPENAI blocks — pending cost-map row)"
        else
          fail "Off-peak pricing missing on $off_peak_model's OpenAI deployment (pending cost-map row — the emitted model_info is the only source)"
        fi
      fi
    done
    # Verify off-peak pricing is NOT present for models without an OFF_PEAK_PRICING entry
    # (neither of the model's two deployment blocks may carry it)
    for model_entry in "${MODELS[@]}"; do
      no_off_peak_model="${model_entry%%:*}"
      model_has_off_peak=false
      for off_peak_entry in "${OFF_PEAK_PRICING[@]}"; do
        if [ "${off_peak_entry%%|*}" = "$no_off_peak_model" ]; then
          model_has_off_peak=true
          break
        fi
      done
      if [ "$model_has_off_peak" = true ]; then
        continue
      fi
      NO_OFF_PEAK=$(deployment_block "$CONFIG_FILE" "$no_off_peak_model" | grep -c 'off_peak_pricing:' || true); NO_OFF_PEAK=${NO_OFF_PEAK:-0}
      NO_OFF_PEAK_CLAUDE=$(deployment_block "$CONFIG_FILE" "claude-$no_off_peak_model" | grep -c 'off_peak_pricing:' || true); NO_OFF_PEAK_CLAUDE=${NO_OFF_PEAK_CLAUDE:-0}
      if [ "$((NO_OFF_PEAK + NO_OFF_PEAK_CLAUDE))" -eq 0 ]; then
        pass "No off-peak pricing for $no_off_peak_model (correct)"
      else
        fail "Off-peak pricing incorrectly present for $no_off_peak_model ($((NO_OFF_PEAK + NO_OFF_PEAK_CLAUDE)) blocks)"
      fi
    done

    # ── P8: claude-* passthrough drift (the caching enablers) ──
    # supported_endpoints with /v1/messages + cache_control_ttl: true are
    # what enable Claude Code prompt caching through the native passthrough
    # (~5x cheaper warm requests, 3c-verified). A silent regression — 02
    # regenerated without them — restores full-price billing; these checks
    # catch it.
    for model_entry in "${MODELS[@]}"; do
      IFS=':' read -r passthrough_model _ <<< "$model_entry"
      PASSTHROUGH_BLOCK=$(deployment_block "$CONFIG_FILE" "claude-$passthrough_model")
      if printf '%s' "$PASSTHROUGH_BLOCK" | grep -q 'supported_endpoints:' && printf '%s' "$PASSTHROUGH_BLOCK" | grep -q '/v1/messages'; then
        pass "claude-$passthrough_model: supported_endpoints includes /v1/messages (native passthrough)"
      else
        fail "claude-$passthrough_model: supported_endpoints missing /v1/messages — the passthrough is OFF; re-run scripts/02_litellm.sh"
      fi
      if printf '%s' "$PASSTHROUGH_BLOCK" | grep -q 'cache_control_ttl: true'; then
        pass "claude-$passthrough_model: cache_control_ttl true (cache_control survives the wire)"
      else
        fail "claude-$passthrough_model: cache_control_ttl not true — prompt caching would break; re-run scripts/02_litellm.sh"
      fi
    done

    # ── Pricing drift: models.sh vs the container's huawei_maas cost map ──
    # The manual Anthropic-side model_info must stay value-identical to the
    # native huawei_maas/* rows of the cost map inside the running container
    # (costs, context/output limits, off-peak block — compared whole-object,
    # schedule keys exact, rate keys float-tolerant). Pending-cost-map models
    # (COST_MAP_PENDING_MODELS — no cost-map row in the installed LiteLLM)
    # are instead validated against their emitted model_info in the live
    # config. Warned-skip when the container is not running (e.g.
    # fresh-install validation pre-docker).
    # Dry-run purity: no docker calls in --dry-run (structure checks only).
    if [ "$DRY_RUN" = true ]; then
      warn "Pricing drift check skipped (dry-run)"
    elif docker compose -f "$PROJECT_DIR/docker-compose.yml" ps litellm --format '{{.State}}' 2>/dev/null | grep -q running; then
      DRIFT_JSON="["
      _first=1
      for model_entry in "${MODELS[@]}"; do
        IFS=':' read -r m _ _ _ max_in max_out in_cost out_cost cache_read _ <<< "$model_entry"
        op_json=null
        _op=$(get_off_peak_pricing "$m" 2>/dev/null || true)
        if [ -n "$_op" ]; then op_json="$_op"; fi
        _pending=false
        if is_cost_map_pending "$m"; then _pending=true; fi
        [ "$_first" -eq 1 ] || DRIFT_JSON+=","
        _first=0
        DRIFT_JSON+="{\"model\":\"$m\",\"input\":$in_cost,\"output\":$out_cost,\"cache_read\":$cache_read,\"max_input\":$max_in,\"max_output\":$max_out,\"off_peak\":$op_json,\"pending\":$_pending}"
      done
      DRIFT_JSON+="]"
      DRIFT_RESULT=$(printf '%s' "$DRIFT_JSON" | docker compose -f "$PROJECT_DIR/docker-compose.yml" exec -T litellm python -c '
import sys, json
cat = json.load(sys.stdin)
import litellm
m = litellm.model_cost
errs = []
RATE_KEYS = ("input_cost_per_token", "output_cost_per_token", "cache_read_input_token_cost", "cache_creation_input_token_cost")
checked = 0
pending = 0
for c in cat:
    name = c["model"]
    if c.get("pending"):
        pending += 1  # no cost-map row by definition — validated host-side below
        continue
    checked += 1
    row = m.get("huawei_maas/" + name)
    if row is None:
        errs.append(name + ": no huawei_maas row in cost map")
        continue
    for cat_key, row_key in (("input", "input_cost_per_token"), ("output", "output_cost_per_token"), ("cache_read", "cache_read_input_token_cost"), ("max_input", "max_input_tokens"), ("max_output", "max_output_tokens")):
        got = row.get(row_key)
        if got is None or abs(float(got) - float(c[cat_key])) > 1e-15:
            errs.append(name + "." + row_key + ": catalog " + str(c[cat_key]) + " vs cost map " + str(got))
    op = c["off_peak"]
    row_op = row.get("off_peak_pricing")
    if op is None:
        if row_op:
            errs.append(name + ".off_peak: catalog none vs cost map present")
    elif not row_op:
        errs.append(name + ".off_peak: catalog present vs cost map none")
    else:
        # Whole-object comparison: schedule keys (hours_utc, weekday_
        # timezone, windows) exact; rate keys float-tolerant. Handles both
        # the simple hours_utc form and the weekday-windows form.
        keys = set(op) | {k for k in row_op if k in RATE_KEYS or k in ("hours_utc", "weekday_timezone", "windows")}
        for k in sorted(keys):
            if k not in op or k not in row_op:
                errs.append(name + ".off_peak." + k + ": present in one, absent in the other")
            elif k in RATE_KEYS:
                if abs(float(op[k]) - float(row_op[k])) > 1e-15:
                    errs.append(name + ".off_peak." + k + ": catalog " + str(op[k]) + " vs cost map " + str(row_op[k]))
            elif json.dumps(op[k], sort_keys=True) != json.dumps(row_op[k], sort_keys=True):
                errs.append(name + ".off_peak." + k + ": catalog " + json.dumps(op[k], sort_keys=True) + " vs cost map " + json.dumps(row_op[k], sort_keys=True))
if errs:
    print("DRIFT")
    for e in errs:
        print("  " + e)
else:
    print("OK " + str(checked) + " checked, " + str(pending) + " pending")
' 2>/dev/null) || DRIFT_RESULT="EXEC-FAILED"
      case "$DRIFT_RESULT" in
        "OK "*)
          pass "Pricing drift: catalog matches the container cost map (${DRIFT_RESULT#OK })"
          ;;
        DRIFT*)
          fail "Pricing drift: models.sh vs container cost map"
          printf '%s\n' "$DRIFT_RESULT" | while IFS= read -r _dl; do
            [ "$_dl" = "DRIFT" ] || log_dim "  $_dl"
          done
          ;;
        *)
          warn "Pricing drift check could not run (container exec failed)"
          ;;
      esac

      # Pending-cost-map models (COST_MAP_PENDING_MODELS): the container's
      # cost map has no row for them (that is what pending means) — their
      # emitted model_info in the live config is the only pricing source,
      # so validate it against the catalog (the emission path: field names,
      # placement, off-peak JSON validity — a mismatch is a broken emission
      # or a stale config; re-run 02).
      for _pm in "${COST_MAP_PENDING_MODELS[@]}"; do
        for model_entry in "${MODELS[@]}"; do
          [ "${model_entry%%:*}" = "$_pm" ] || continue
          IFS=':' read -r m _ _ _ _pm_max_in _pm_max_out _pm_in _pm_out _pm_cache_read _ <<< "$model_entry"
          _pm_op=$(get_off_peak_pricing "$_pm" 2>/dev/null || true)
          if [ -n "$_pm_op" ]; then _pm_op_json="$_pm_op"; else _pm_op_json=null; fi
          _pm_expected="{\"model\":\"$_pm\",\"input\":$_pm_in,\"output\":$_pm_out,\"cache_read\":$_pm_cache_read,\"max_input\":$_pm_max_in,\"max_output\":$_pm_max_out,\"off_peak\":$_pm_op_json}"
          _pm_block=$(deployment_block "$CONFIG_FILE" "$_pm")
          PENDING_RESULT=$(printf '%s' "$_pm_block" | python3 -c '
import sys, json, re
expected = json.loads(sys.argv[1])
block = sys.stdin.read()
errs = []
def field(name):
    m = re.search(r"^\s*" + re.escape(name) + r":\s*(.+?)\s*$", block, re.M)
    return m.group(1) if m else None
for exp_key, blk_key in (("max_input", "max_input_tokens"), ("max_output", "max_output_tokens"), ("input", "input_cost_per_token"), ("output", "output_cost_per_token")):
    got = field(blk_key)
    if got is None or abs(float(got) - float(expected[exp_key])) > 1e-15:
        errs.append(blk_key + ": catalog " + str(expected[exp_key]) + " vs emitted " + str(got))
got = field("cache_read_input_token_cost")
if float(expected["cache_read"]) != 0:
    if got is None or abs(float(got) - float(expected["cache_read"])) > 1e-15:
        errs.append("cache_read_input_token_cost: catalog " + str(expected["cache_read"]) + " vs emitted " + str(got))
elif got is not None and abs(float(got)) > 0:
    errs.append("cache_read_input_token_cost: catalog 0 vs emitted " + got)
op = field("off_peak_pricing")
if expected["off_peak"] is None:
    if op is not None:
        errs.append("off_peak_pricing: catalog none vs emitted present")
elif op is None:
    errs.append("off_peak_pricing: catalog present vs emitted missing")
else:
    try:
        if json.loads(op) != expected["off_peak"]:
            errs.append("off_peak_pricing: emitted differs from catalog")
    except Exception:
        errs.append("off_peak_pricing: emitted is not valid JSON")
if errs:
    print("DRIFT")
    for e in errs:
        print("  " + e)
else:
    print("OK")
' "$_pm_expected" 2>/dev/null) || PENDING_RESULT="EXEC-FAILED"
          case "$PENDING_RESULT" in
            OK)
              pass "Pricing drift (pending): $_pm's emitted model_info matches the catalog"
              ;;
            DRIFT*)
              fail "Pricing drift (pending): $_pm's emitted model_info vs catalog"
              printf '%s\n' "$PENDING_RESULT" | while IFS= read -r _dl; do
                [ "$_dl" = "DRIFT" ] || log_dim "  $_dl"
              done
              ;;
            *)
              warn "Pricing drift (pending) could not run for $_pm (host python failed)"
              ;;
          esac
          break
        done
      done
    else
      warn "Pricing drift check skipped (litellm container not running)"
    fi
  else
    warn "litellm_config.yaml not found — run scripts/02_litellm.sh"
  fi

  echo ""
  log_info "A5. Inference smoke test (all models)"
  if [ "$DRY_RUN" = true ]; then
    skip "Inference smoke test"
  elif [ -n "${LITELLM_MASTER_KEY:-}" ]; then
    for model_entry in "${MODELS[@]}"; do
      IFS=':' read -r model_name _ <<< "$model_entry"
      if curl -sf -m 30 "$LITELLM_URL/v1/chat/completions" \
           --config - \
           -H "Content-Type: application/json" \
           -d "{\"model\":\"$model_name\",\"messages\":[{\"role\":\"user\",\"content\":\"ok\"}],\"max_tokens\":1}" >/dev/null 2>&1 <<CURLCFG; then
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
        pass "Inference ($model_name): responded"
      else
        fail "Inference ($model_name): did not respond"
      fi
    done

    # The claude-* passthrough deployments serve only /v1/messages (LiteLLM's
    # health probe 404s them by design — see A3); smoke-test that path
    # directly so the A3 known-shape classification is backed by a positive
    # test, regardless of which coding tools are installed.
    echo ""
    log_info "A5b. Messages passthrough smoke test (claude-* models)"
    for model_entry in "${MODELS[@]}"; do
      IFS=':' read -r model_name _ <<< "$model_entry"
      CLAUDE_MODEL="claude-$model_name"
      if curl -sf -m 30 "$LITELLM_URL/v1/messages" \
           --config - \
           -H "Content-Type: application/json" \
           -H "anthropic-version: 2023-06-01" \
           -d "{\"model\":\"$CLAUDE_MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"ok\"}],\"max_tokens\":1}" >/dev/null 2>&1 <<CURLCFG; then
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
        pass "Messages passthrough ($CLAUDE_MODEL): responded"
      else
        fail "Messages passthrough ($CLAUDE_MODEL): did not respond"
      fi
    done
  else
    skip "Inference smoke test (LITELLM_MASTER_KEY not set)"
  fi

  echo ""
fi

# ════════════════════════════════════════════════════════════════════════════
# SECTION B: opencode Configuration Validation
# ════════════════════════════════════════════════════════════════════════════
if [ "$RUN_OPENCODE" = true ] && ! command -v opencode &>/dev/null; then
  log_step "B. opencode Configuration"
  log_dim "opencode not installed — section skipped (install via scripts/03a_opencode.sh, or pass --skip-opencode)"
  echo ""
elif [ "$RUN_OPENCODE" = true ]; then
  log_step "B. opencode Configuration"

  OPENCODE_DIR="$HOME/.config/opencode"
  CONFIG_FILE=""
  [ -f "$OPENCODE_DIR/opencode.json" ] && CONFIG_FILE="$OPENCODE_DIR/opencode.json"

  echo ""
  log_info "B1. opencode binary"
  check_binary_installed opencode
  # Floor assertion: the native v2 config (plugins[]/agents/permissions/
  # mcp.servers) requires opencode >= OPENCODE_MIN_VERSION. Without this gate
  # an older v1 host silently misreads the migrated config.
  if command -v opencode &>/dev/null; then
    OPENCODE_VER=$(opencode --version 2>/dev/null | sed 's/^opencode *//; s/^v//' | tr -d '[:space:]' || true)
    if [ -z "$OPENCODE_VER" ]; then
      warn "opencode version could not be determined (need >= $OPENCODE_MIN_VERSION)"
    elif version_ge "$OPENCODE_VER" "$OPENCODE_MIN_VERSION"; then
      pass "opencode $OPENCODE_VER >= required $OPENCODE_MIN_VERSION"
    else
      fail "opencode $OPENCODE_VER < required $OPENCODE_MIN_VERSION — re-run scripts/03a_opencode.sh to upgrade"
    fi
  fi
  # The .env credential record: written by 03a after minting/reuse
  if [ -n "${OPENCODE_VIRTUAL_KEY:-}" ]; then
    pass "OPENCODE_VIRTUAL_KEY recorded in .env"
  else
    warn "OPENCODE_VIRTUAL_KEY not recorded in .env — re-run scripts/03a_opencode.sh to record it"
  fi

  echo ""
  log_info "B2. Config files"
  if [ -n "$CONFIG_FILE" ]; then
    pass "opencode.json exists: $CONFIG_FILE"
    CLEAN_CONFIG=$(strip_jsonc "$CONFIG_FILE")
    if echo "$CLEAN_CONFIG" | jq -e . >/dev/null 2>&1; then
      pass "Config parses as valid JSON"
    else
      fail "Config is not valid JSON — fix syntax or re-run: ./scripts/03a_opencode.sh"
    fi
  else
    fail "opencode.json not found in $OPENCODE_DIR"
  fi

  if [ -f "$OPENCODE_DIR/oh-my-opencode-slim.json" ] || [ -f "$OPENCODE_DIR/oh-my-opencode-slim.jsonc" ]; then
    pass "oh-my-opencode-slim.json exists"
  else
    fail "oh-my-opencode-slim.json not found in $OPENCODE_DIR"
  fi

  echo ""
  log_info "B3. Provider configuration"
  # The check list — single source for both the present and absent paths:
  # the absent-path fail_n count derives from the array length (+1 perms),
  # so adding a check here can never drift the skip count.
  B3_CHECKS=(
    "LiteLLM provider defined" '.provider.LiteLLM'
    "LiteLLM baseURL is 127.0.0.1:4000" '.provider.LiteLLM.options.baseURL == "http://127.0.0.1:4000"'
    "LiteLLM apiKey set" '.provider.LiteLLM.options.apiKey'
    "LiteLLM apiKey starts with sk-" '(.provider.LiteLLM.options.apiKey | startswith("sk-"))'
    "LiteLLM has $MODEL_COUNT+ models" ".provider.LiteLLM.models | keys | length >= $MODEL_COUNT"
    # opencode <= 2.5.x: the slim installer writes plugin entries as OBJECTS
    # ({package: "oh-my-opencode-slim@X.Y.Z"}). opencode 2.6.4+: plain
    # STRINGS ("oh-my-opencode-slim") — the version pin moves to the
    # package.json lockfile the installer writes (the 4d U2 sandbox found
    # this). Exact match on the bare name OR the pinned form — startswith
    # alone would accept prefix-colliding impostors (oracle M2). The
    # installed VERSION is verified by B4's $schema check either way.
    "oh-my-opencode-slim plugin installed (pinned or lockfile form)" '([.plugins[]? | select((type == "string" and ((. == "oh-my-opencode-slim") or (. | startswith("oh-my-opencode-slim@")))) or (((.package? // "") == "oh-my-opencode-slim") or ((.package? // "") | startswith("oh-my-opencode-slim@"))))] | length) > 0'
    "explore agent disabled" '.agents.explore.disabled == true'
    "general agent disabled" '.agents.general.disabled == true'
    "websearch provider is tinyfish" '.websearch.provider == "tinyfish"'
    "websearch permission allowed" '.permissions | any(.action == "websearch" and .effect == "allow")'
  )
  if [ -n "$CONFIG_FILE" ]; then
    CLEAN_CONFIG=$(strip_jsonc "$CONFIG_FILE")

    # Huawei-MaaS direct provider is optional — 03a_opencode.sh omits it when
    # no direct MaaS key is given ("press Enter to skip direct provider").
    # Only validate it when present; otherwise report as skipped.
    # (stdout redirected: this is a presence gate, not a reported check)
    if jqc "$CLEAN_CONFIG" '.provider["Huawei-MaaS"]' >/dev/null; then
      check_jq "$CLEAN_CONFIG" "${B3_CHECKS[@]}" \
        "Huawei-MaaS provider defined" '.provider["Huawei-MaaS"]' \
        "Huawei-MaaS has $MODEL_COUNT+ models" ".provider[\"Huawei-MaaS\"].models | keys | length >= $MODEL_COUNT"
    else
      check_jq "$CLEAN_CONFIG" "${B3_CHECKS[@]}"
      skip "Huawei-MaaS provider defined (direct provider not configured)"
      skip "Huawei-MaaS has $MODEL_COUNT+ models (direct provider not configured)"
    fi

    check_perms_600 "Config file" "$CONFIG_FILE"
  else
    # Absent config: the count derives from the same list — the base pairs
    # + the optional direct-provider pair when a MaaS key is configured
    # (mirrors the presence gate above) + the perms check.
    SKIP_PAIRS=$(( ${#B3_CHECKS[@]} / 2 ))
    if [ -n "${HUAWEI_MAAS_API_KEY:-}" ] && [ "$HUAWEI_MAAS_API_KEY" != "<HUAWEI_MAAS_API_KEY>" ]; then
      SKIP_PAIRS=$((SKIP_PAIRS + 2))
    fi
    SKIP_N=$((SKIP_PAIRS + 1))
    fail_n "$SKIP_N" "No opencode config file — skipping $SKIP_N config checks"
  fi

  echo ""
  log_info "B4. oh-my-opencode-slim preset"
  # The preset check list — single source for both paths (see B3): the
  # absent-path count derives from the array length (+3: B4a, B4b, perms).
  B4_CHECKS=(
    "LiteLLM-Default preset" '.presets["LiteLLM-Default"]'
    "Huawei-MaaS-Default direct preset" '.presets["Huawei-MaaS-Default"]'
    "Default is LiteLLM-Default" '.preset == "LiteLLM-Default"'
    "Balanced presets removed (with glm-5.1/glm-5.2)" '(.presets["LiteLLM-Balanced"] // null) == null and (.presets["Huawei-MaaS-Balanced"] // null) == null'
    "Orchestrator model is glm-5.3" '.presets["LiteLLM-Default"].orchestrator.model[0] == "LiteLLM/glm-5.3"'
    "Orchestrator single-model (no fallback)" '(.presets["LiteLLM-Default"].orchestrator.model | length) == 1'
    "Oracle model is glm-5.3" '.presets["LiteLLM-Default"].oracle.model[0] == "LiteLLM/glm-5.3"'
    "Oracle single-model (no fallback)" '(.presets["LiteLLM-Default"].oracle.model | length) == 1'
    "Council agent model is deepseek" '.presets["LiteLLM-Default"].council.model[0] == "LiteLLM/deepseek-v4.1-flash-1214"'
    "Librarian model is deepseek" '.presets["LiteLLM-Default"].librarian.model[0] == "LiteLLM/deepseek-v4.1-flash-1214"'
    "Explorer model is deepseek" '.presets["LiteLLM-Default"].explorer.model[0] == "LiteLLM/deepseek-v4.1-flash-1214"'
    "Designer model is deepseek" '.presets["LiteLLM-Default"].designer.model[0] == "LiteLLM/deepseek-v4.1-flash-1214"'
    "Fixer model is deepseek" '.presets["LiteLLM-Default"].fixer.model[0] == "LiteLLM/deepseek-v4.1-flash-1214"'
    "Observer model is deepseek" '.presets["LiteLLM-Default"].observer.model[0] == "LiteLLM/deepseek-v4.1-flash-1214"'
    "All agents single-model (no fallback chains)" '([.presets["LiteLLM-Default"][].model | length] | all(. == 1))'
    "No agents disabled (observer enabled)" '.disabled_agents == []'
    "Fallback disabled" '.fallback.enabled == false'
    "Fallback has no chains (v2 format)" '(.fallback.chains // null) == null'
    "Council presets defined" '.council.presets'
    "Council has 3 councillors" '(.council.presets.default | keys | length) == 3'
    "Council alpha is glm-5.3" '.council.presets.default.alpha.model[0] == "LiteLLM/glm-5.3"'
    "Council beta is glm-5.3" '.council.presets.default.beta.model[0] == "LiteLLM/glm-5.3"'
    "Council gamma is deepseek" '.council.presets.default.gamma.model[0] == "LiteLLM/deepseek-v4.1-flash-1214"'
    "Councillors single-model (no fallback chains)" '([.council.presets.default[].model | length] | all(. == 1))'
    "Huawei-MaaS-Default orchestrator is glm-5.3" '.presets["Huawei-MaaS-Default"].orchestrator.model[0] == "Huawei-MaaS/glm-5.3"'
  )
  SLIM_CONFIG=""
  if [ -f "$OPENCODE_DIR/oh-my-opencode-slim.json" ]; then
    SLIM_CONFIG="$OPENCODE_DIR/oh-my-opencode-slim.json"
  elif [ -f "$OPENCODE_DIR/oh-my-opencode-slim.jsonc" ]; then
    SLIM_CONFIG="$OPENCODE_DIR/oh-my-opencode-slim.jsonc"
  fi

  if [ -n "$SLIM_CONFIG" ]; then
    CLEAN_SLIM=$(strip_jsonc "$SLIM_CONFIG")
    check_jq "$CLEAN_SLIM" "${B4_CHECKS[@]}"

    # B4a: v3-removed keys must be absent (slim 3.x drops them with a
    # warning at load; a config still carrying them is stale)
    if printf '%s' "$CLEAN_SLIM" | jq -e \
        '(.backgroundJobs.readContextMinLines // null) == null and (.backgroundJobs.readContextMaxFiles // null) == null' \
        >/dev/null 2>&1; then
      pass "No v3-removed backgroundJobs keys (readContext*)"
    else
      fail "Slim config carries v3-removed keys (readContextMinLines/readContextMaxFiles)"
      log_dim "  Fix: ./scripts/03a_opencode.sh (regenerates config from template)"
    fi

    # B4b: Verify Huawei-MaaS presets match LiteLLM presets (prefix substitution)
    if LL_DEF=$(echo "$CLEAN_SLIM" | jq -c '.presets["LiteLLM-Default"]' 2>/dev/null) && \
       HM_DEF=$(echo "$CLEAN_SLIM" | jq -c '.presets["Huawei-MaaS-Default"]' 2>/dev/null); then
      LL_DEF_SUB=$(echo "$LL_DEF" | sed 's|LiteLLM/|Huawei-MaaS/|g')
      if [ "$LL_DEF_SUB" = "$HM_DEF" ]; then
        pass "Huawei-MaaS-Default = LiteLLM-Default (prefix substitution)"
      else
        fail "Huawei-MaaS-Default drifts from LiteLLM-Default"
      fi
    else
      fail "B4b: cannot read presets (corrupt slim config)"
    fi

    check_perms_600 "Slim config" "$SLIM_CONFIG"

    # M1: Slim plugin version match
    EXPECTED_SLIM=$(slim_version "$PROJECT_DIR")
    INSTALLED_SLIM=$(printf '%s' "$CLEAN_SLIM" | jq -r '."$schema"' 2>/dev/null \
      | sed 's|.*oh-my-opencode-slim@||;s|/.*||' 2>/dev/null || true)
    if [ -n "$EXPECTED_SLIM" ] && [ -n "$INSTALLED_SLIM" ]; then
      if [ "$EXPECTED_SLIM" = "$INSTALLED_SLIM" ]; then
        pass "Slim version: $INSTALLED_SLIM (matches 03a_opencode.sh)"
      else
        fail "Slim version: $INSTALLED_SLIM (expected $EXPECTED_SLIM from 03a_opencode.sh)"
        log_dim "  Fix: ./scripts/03a_opencode.sh (reinstalls plugin at v$EXPECTED_SLIM)"
      fi
    fi
  else
    # Absent config: the count derives from the same list — the preset
    # pairs + B4a + B4b + the perms check.
    fail_n $(( ${#B4_CHECKS[@]} / 2 + 3 )) "No oh-my-opencode-slim config — skipping $(( ${#B4_CHECKS[@]} / 2 + 3 )) preset checks"
  fi

  echo ""
  log_info "B5. Model availability (via proxy)"
  if [ "$DRY_RUN" = true ]; then
    skip "Model catalog reachable"
    skip "Inference smoke test"
  else
    VIRTUAL_KEY=""
    if [ -n "$CONFIG_FILE" ]; then
      VIRTUAL_KEY=$(printf '%s' "$CLEAN_CONFIG" | jq -r '.provider.LiteLLM.options.apiKey // empty' 2>/dev/null)
    fi
    [ -z "$VIRTUAL_KEY" ] && VIRTUAL_KEY="${LITELLM_MASTER_KEY:-}"

    if [ -z "$VIRTUAL_KEY" ]; then
      fail "No API key for model checks"
    else
      MODELS_JSON=$(curl -sf -m 10 "$LITELLM_URL/v1/models" \
        --config - 2>/dev/null <<CURLCFG || true
header = "Authorization: Bearer $VIRTUAL_KEY"
CURLCFG
)

      if [ -z "$MODELS_JSON" ] || ! printf '%s' "$MODELS_JSON" | jq -e '.data | length > 0' >/dev/null 2>&1; then
        fail "Model catalog not reachable or empty"
      else
        pass "Model catalog reachable"
        LITELLM_MODEL_COUNT=$(printf '%s' "$MODELS_JSON" | jq '.data | length' 2>/dev/null)
        MODEL_LIST=$(printf '%s' "$MODELS_JSON" | jq -r '.data[].id' 2>/dev/null)
        log_dim "Discovered $LITELLM_MODEL_COUNT model(s): $(echo "$MODEL_LIST" | tr '\n' ' ' | sed 's/ $//')"

        SMOKE_MODEL="deepseek-v4.1-flash-1214"
        if curl -sf -m 30 "$LITELLM_URL/v1/chat/completions" \
            --config - \
            -H "Content-Type: application/json" \
            -d "{\"model\":\"$SMOKE_MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"ok\"}],\"max_tokens\":1}" >/dev/null 2>&1 <<CURLCFG; then
header = "Authorization: Bearer $VIRTUAL_KEY"
CURLCFG
          pass "Inference smoke test: $SMOKE_MODEL responded"
        else
          fail "Inference smoke test: $SMOKE_MODEL did not respond"
        fi

        # M6: Model catalog matches models.sh
        # MODEL_LIST was populated above from the authenticated /v1/models
        # response. Do NOT re-fetch without auth — with auth required the
        # unauthenticated request returns 401 and clobbers the good value,
        # silently skipping every per-model catalog check below.
        if [ -n "$MODEL_LIST" ]; then
          for model_entry in "${MODELS[@]}"; do
            IFS=':' read -r model_name _ <<< "$model_entry"
            if printf '%s\n' "$MODEL_LIST" | grep -qx "$model_name"; then
              pass "Model $model_name in LiteLLM catalog"
            else
              fail "Model $model_name missing from LiteLLM catalog"
            fi
            if printf '%s\n' "$MODEL_LIST" | grep -qx "claude-$model_name"; then
              pass "Model claude-$model_name in LiteLLM catalog"
            else
              fail "Model claude-$model_name missing from LiteLLM catalog"
            fi
          done
        else
          fail "Model list empty — catalog checks skipped"
        fi
      fi
    fi
  fi

  echo ""
fi

# ════════════════════════════════════════════════════════════════════════════
# SECTION C: Observability (Prometheus + Grafana)
# ════════════════════════════════════════════════════════════════════════════
if [ "$RUN_OBSERVABILITY" = true ]; then
  echo ""
  log_step "C. Observability"

  echo ""
  log_info "C1. Prometheus"
  if [ "$DRY_RUN" = true ]; then
    skip "Prometheus reachability"
  elif curl -sf -m 5 http://127.0.0.1:9090/-/ready >/dev/null 2>&1; then
    pass "Prometheus reachable at :9090"

    # M4: Prometheus retention applied
    # (No dry-run guard needed: the elif above is only reached when DRY_RUN is
    # false — the leading if branch already skipped dry runs.)
    EXPECTED_RET="${PROMETHEUS_RETENTION:-30d}"
    ACTUAL_RET=$(curl -sf -m 5 http://127.0.0.1:9090/api/v1/status/flags 2>/dev/null \
      | jq -r '.data."storage.tsdb.retention.time" // empty' 2>/dev/null || true)
    if [ -n "$ACTUAL_RET" ]; then
      if [ "$ACTUAL_RET" = "$EXPECTED_RET" ]; then
        pass "Prometheus retention: $ACTUAL_RET (matches .env)"
      else
        warn "Prometheus retention: $ACTUAL_RET (expected $EXPECTED_RET from .env)"
      fi
    else
      skip "Prometheus retention (flags API not available)"
    fi
  else
    fail "Prometheus not reachable at :9090"
  fi

  echo ""
  log_info "C2. LiteLLM metrics endpoint"
  if [ "$DRY_RUN" = true ]; then
    skip "LiteLLM /metrics endpoint"
  elif curl -sf -L -m 5 http://127.0.0.1:4000/metrics >/dev/null 2>&1; then
    METRIC_LINES=$(curl -sf -L -m 5 http://127.0.0.1:4000/metrics 2>/dev/null | grep -c '^litellm_' || true)
    if [ "$METRIC_LINES" -gt 0 ]; then
      pass "LiteLLM /metrics active ($METRIC_LINES metric series)"
    else
      warn "LiteLLM /metrics responds but no litellm_ metrics found"
    fi
  else
    fail "LiteLLM /metrics endpoint not responding"
  fi

  echo ""
  log_info "C3. Prometheus scraping LiteLLM"
  if [ "$DRY_RUN" = true ]; then
    skip "Prometheus scrape check"
  else
    SCRAPE_COUNT=""
    for _attempt in 1 2 3; do
      SCRAPE_COUNT=$(curl -sf -g -m 10 "http://127.0.0.1:9090/api/v1/query?query=up{job=\"litellm\"}" 2>/dev/null | jq -r '.data.result[0].value[1] // empty' 2>/dev/null || true)
      if [ "$SCRAPE_COUNT" = "1" ]; then
        break
      fi
      [ "$_attempt" -lt 3 ] && { log_dim "  waiting for first scrape..."; sleep 5; }
    done
    if [ "$SCRAPE_COUNT" = "1" ]; then
      pass "Prometheus is scraping LiteLLM (up=1)"

      # L4: Prometheus self-monitoring
      PROM_SELF=$(curl -sf -g -m 10 'http://127.0.0.1:9090/api/v1/query?query=up{job="prometheus"}' 2>/dev/null \
        | jq -r '.data.result[0].value[1] // empty' 2>/dev/null || true)
      if [ "$PROM_SELF" = "1" ]; then
        pass "Prometheus self-monitoring active (up=1)"
      else
        warn "Prometheus not scraping itself (up=$PROM_SELF)"
      fi
    elif [ -n "$SCRAPE_COUNT" ]; then
      fail "Prometheus scraping LiteLLM but target is down (up=$SCRAPE_COUNT)"
    else
      warn "Prometheus has not scraped LiteLLM yet — may need a few seconds"
    fi
  fi

  echo ""
  log_info "C4. Grafana"
  if [ "$DRY_RUN" = true ]; then
    skip "Grafana reachability"
  elif curl -sf -m 5 http://127.0.0.1:3000/api/health >/dev/null 2>&1; then
    GRAFANA_DB_COUNT=$(curl -sf -m 5 --config - "http://127.0.0.1:3000/api/search?query=oh-my-coding" 2>/dev/null <<<"user = \"admin:${GRAFANA_ADMIN_PASSWORD:-admin}\"" | jq 'length' 2>/dev/null || echo 0)
    if [ "$GRAFANA_DB_COUNT" -gt 0 ]; then
      pass "Grafana reachable with dashboard provisioned"
      DS_NAME=$(curl -sf -m 5 --config - "http://127.0.0.1:3000/api/datasources/name/Prometheus" 2>/dev/null <<<"user = \"admin:${GRAFANA_ADMIN_PASSWORD:-admin}\"" | jq -r '.name // empty' 2>/dev/null || true)
       if [ "$DS_NAME" = "Prometheus" ]; then
         pass "Grafana Prometheus datasource configured"
       else
         warn "Grafana Prometheus datasource not found or not connected"
       fi

       # M5: Grafana dashboard has panels
       DASHBOARD_JSON=$(curl -sf -m 5 --config - \
         "http://127.0.0.1:3000/api/dashboards/uid/oh-my-coding-maas-gateway" 2>/dev/null <<<"user = \"admin:${GRAFANA_ADMIN_PASSWORD:-admin}\"" || true)
       if [ -n "$DASHBOARD_JSON" ]; then
          PANEL_COUNT=$(printf '%s' "$DASHBOARD_JSON" | jq '.dashboard.panels | length' 2>/dev/null || echo "0")
          # Expected count is derived from the repo's dashboard JSON — a
          # dashboard edit changes both sides together, so this check never
          # drifts from the source of truth (the hardcoded-43 era is over).
          DASHBOARD_REPO_JSON="$PROJECT_DIR/configs/grafana/dashboards/main.json"
          if [ -f "$DASHBOARD_REPO_JSON" ]; then
            EXPECTED_ROWS=$(jq '[.panels[] | select(.type == "row")] | length' "$DASHBOARD_REPO_JSON" 2>/dev/null || echo "0")
            EXPECTED_TOTAL=$(jq '.panels | length' "$DASHBOARD_REPO_JSON" 2>/dev/null || echo "0")
            EXPECTED_VIZ=$((EXPECTED_TOTAL - EXPECTED_ROWS))
            if [ "$PANEL_COUNT" = "$EXPECTED_TOTAL" ]; then
              pass "Grafana dashboard has $EXPECTED_TOTAL panels ($EXPECTED_ROWS rows + $EXPECTED_VIZ visualization, matches the repo JSON)"
            else
              fail "Grafana dashboard has $PANEL_COUNT panels (expected $EXPECTED_TOTAL = $EXPECTED_ROWS rows + $EXPECTED_VIZ visualization, from configs/grafana/dashboards/main.json)"
            fi
          else
            skip "Grafana dashboard panel count (repo dashboard JSON not found)"
          fi
       else
         skip "Grafana dashboard panel count (API not reachable)"
       fi
    else
      warn "Grafana reachable but dashboard not found — check provisioning"
    fi
  else
    fail "Grafana not reachable at :3000"
  fi

  echo ""
fi

# ════════════════════════════════════════════════════════════════════════════
# SECTION D: Codex CLI Configuration Validation
# ════════════════════════════════════════════════════════════════════════════
if [ "$RUN_CODEX" = true ] && ! command -v codex &>/dev/null; then
  echo ""
  log_step "D. Codex CLI Configuration"
  log_dim "codex not installed — section skipped (install via scripts/03b_codex.sh, or pass --skip-codex)"
elif [ "$RUN_CODEX" = true ]; then
  echo ""
  log_step "D. Codex CLI Configuration"

  CODEX_DIR="$HOME/.codex"
  CODEX_CONFIG="$CODEX_DIR/config.toml"

  echo ""
  log_info "D1. Codex CLI binary"
  check_binary_installed codex
  # The .env credential record: written by 03b after minting/reuse
  if [ -n "${CODEX_VIRTUAL_KEY:-}" ]; then
    pass "CODEX_VIRTUAL_KEY recorded in .env"
  else
    warn "CODEX_VIRTUAL_KEY not recorded in .env — re-run scripts/03b_codex.sh to record it"
  fi

  echo ""
  log_info "D2. Config file"
  if [ -f "$CODEX_CONFIG" ]; then
    pass "config.toml exists: $CODEX_CONFIG"
  else
    fail "config.toml not found in $CODEX_DIR"
  fi

  echo ""
  log_info "D3. Provider configuration"
  # The check list — single source for both paths (see B3). These are TOML
  # greps (not jq pairs), so the runner is a grep loop; the default-model
  # check extracts its value and stays custom.
  D3_CHECKS=(
    "model provider base_url points to LiteLLM proxy" 'base_url[[:space:]]*=[[:space:]]*"http://127.0.0.1:4000/v1"'
    "env_key set to LITELLM_CODEX_API_KEY" 'env_key[[:space:]]*=[[:space:]]*"LITELLM_CODEX_API_KEY"'
    "wire_api set to responses (HTTP SSE)" 'wire_api[[:space:]]*=[[:space:]]*"responses"'
  )
  if [ -f "$CODEX_CONFIG" ]; then
    _d3_i=0
    while [ "$_d3_i" -lt "${#D3_CHECKS[@]}" ]; do
      if grep -qE "${D3_CHECKS[$((_d3_i + 1))]}" "$CODEX_CONFIG" 2>/dev/null; then
        pass "${D3_CHECKS[$_d3_i]}"
      else
        fail "${D3_CHECKS[$_d3_i]}"
      fi
      _d3_i=$((_d3_i + 2))
    done
    if grep -qE '^model[[:space:]]*=[[:space:]]*"[^[:space:]]+"' "$CODEX_CONFIG"; then
      CODEX_MODEL=$(sed -n 's/^model[[:space:]]*=[[:space:]]*"\([^"]*\).*/\1/p' "$CODEX_CONFIG" 2>/dev/null || true)
      pass "default model set: $CODEX_MODEL"
    else
      fail "default model not set"
    fi
    check_perms_600 "Config file" "$CODEX_CONFIG"
  else
    # Absent config: the count derives from the same list — the grep pairs
    # + the model check + the perms check.
    fail_n $(( ${#D3_CHECKS[@]} / 2 + 2 )) "No Codex config file — skipping $(( ${#D3_CHECKS[@]} / 2 + 2 )) provider checks"
  fi

  echo ""
  log_info "D4. Responses API smoke test"
  CODEX_VK=""
  if [ -f "$HOME/.codex/.env" ]; then
    CODEX_VK=$(sed -n 's/^LITELLM_CODEX_API_KEY=\(.*\)/\1/p' "$HOME/.codex/.env" 2>/dev/null || true)
  fi
  if [ -z "$CODEX_VK" ] && [ -n "${LITELLM_CODEX_API_KEY:-}" ]; then
    CODEX_VK="$LITELLM_CODEX_API_KEY"
  fi
  if [ "$DRY_RUN" = true ]; then
    skip "Responses API smoke test"
  elif [ -n "$CODEX_VK" ]; then
    SMOKE_MODEL="deepseek-v4.1-flash-1214"
    if curl -sf -m 30 "$LITELLM_URL/v1/responses" \
        --config - \
        -H "Content-Type: application/json" \
        -d "{\"model\":\"$SMOKE_MODEL\",\"input\":\"ok\"}" >/dev/null 2>&1 <<CURLCFG; then
header = "Authorization: Bearer $CODEX_VK"
CURLCFG
      pass "Responses API smoke test: $SMOKE_MODEL responded"
    else
      fail "Responses API smoke test: $SMOKE_MODEL did not respond"
    fi
  else
    skip "Responses API smoke test (no API key found)"
  fi

  echo ""
fi

# ════════════════════════════════════════════════════════════════════════════
# SECTION E: Claude Code CLI Configuration Validation
# ════════════════════════════════════════════════════════════════════════════
if [ "$RUN_CLAUDE_CODE" = true ] && ! command -v claude &>/dev/null; then
  echo ""
  log_step "E. Claude Code CLI Configuration"
  log_dim "claude not installed — section skipped (install via scripts/03c_claude_code.sh, or pass --skip-claude-code)"
elif [ "$RUN_CLAUDE_CODE" = true ]; then
  echo ""
  log_step "E. Claude Code CLI Configuration"

  CLAUDE_CONFIG_DIR="$HOME/.claude"
  CLAUDE_SETTINGS="$CLAUDE_CONFIG_DIR/settings.json"

  echo ""
  log_info "E1. Claude Code CLI binary"
  check_binary_installed claude
  # The .env credential record: written by 03c after minting/reuse
  if [ -n "${CLAUDE_CODE_VIRTUAL_KEY:-}" ]; then
    pass "CLAUDE_CODE_VIRTUAL_KEY recorded in .env"
  else
    warn "CLAUDE_CODE_VIRTUAL_KEY not recorded in .env — re-run scripts/03c_claude_code.sh to record it"
  fi

  echo ""
  log_info "E2. Config file"
  if [ -f "$CLAUDE_SETTINGS" ]; then
    pass "settings.json exists: $CLAUDE_SETTINGS"
  else
    fail "settings.json not found in $CLAUDE_CONFIG_DIR"
  fi

  echo ""
  log_info "E3. Provider configuration"
  # The check list — single source for both paths (see B3).
  E3_CHECKS=(
    "ANTHROPIC_BASE_URL points to LiteLLM proxy" '.env.ANTHROPIC_BASE_URL == "http://127.0.0.1:4000"'
    "ANTHROPIC_AUTH_TOKEN set (starts with sk-)" '((.env.ANTHROPIC_AUTH_TOKEN // .env.ANTHROPIC_API_KEY // "") | startswith("sk-"))'
    "default model set (claude-*)" '(.env.ANTHROPIC_MODEL // "" | startswith("claude-"))'
    "modelOverrides recognizes both gateway model IDs" '(([.modelOverrides[]?] | index("claude-glm-5.3")) != null) and (([.modelOverrides[]?] | index("claude-deepseek-v4.1-flash-1214")) != null)'
    "modelPicker lists both gateway models" '(([.modelPicker.options[]?.model] | index("claude-glm-5.3")) != null) and (([.modelPicker.options[]?.model] | index("claude-deepseek-v4.1-flash-1214")) != null)'
    "alias env vars route opus/sonnet/haiku to gateway models" '(.env.ANTHROPIC_DEFAULT_OPUS_MODEL == "claude-glm-5.3") and (.env.ANTHROPIC_DEFAULT_SONNET_MODEL == "claude-glm-5.3") and (.env.ANTHROPIC_DEFAULT_HAIKU_MODEL == "claude-deepseek-v4.1-flash-1214")'
    "CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY=1 (picker lists gateway models)" '.env.CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY == "1"'
  )
  if [ -f "$CLAUDE_SETTINGS" ]; then
    check_jq "$(cat "$CLAUDE_SETTINGS")" "${E3_CHECKS[@]}"
    check_perms_600 "Config file" "$CLAUDE_SETTINGS"
    CLAUDE_VK=$(jq -r '.env.ANTHROPIC_AUTH_TOKEN // .env.ANTHROPIC_API_KEY // empty' "$CLAUDE_SETTINGS" 2>/dev/null || true)
  else
    fail_n $(( ${#E3_CHECKS[@]} / 2 + 1 )) "No Claude Code config — skipping $(( ${#E3_CHECKS[@]} / 2 + 1 )) provider checks"
    CLAUDE_VK=""
  fi

  echo ""
  log_info "E4. Messages API smoke test"
  if [ "$DRY_RUN" = true ]; then
    skip "Messages API smoke test"
  elif [ -n "$CLAUDE_VK" ]; then
    SMOKE_MODEL="claude-deepseek-v4.1-flash-1214"
    if curl -sf -m 30 "$LITELLM_URL/v1/messages" \
        --config - \
        -H "Content-Type: application/json" \
        -H "anthropic-version: 2023-06-01" \
        -d "{\"model\":\"$SMOKE_MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"ok\"}],\"max_tokens\":1}" >/dev/null 2>&1 <<CURLCFG; then
header = "x-api-key: $CLAUDE_VK"
CURLCFG
      pass "Messages API smoke test: $SMOKE_MODEL responded"
    else
      fail "Messages API smoke test: $SMOKE_MODEL did not respond"
    fi
  else
    skip "Messages API smoke test (no API key found)"
  fi

  echo ""
fi

# ════════════════════════════════════════════════════════════════════════════
# SECTION F: Pi Agent Configuration Validation
# ════════════════════════════════════════════════════════════════════════════
if [ "$RUN_PI" = true ] && ! command -v pi &>/dev/null; then
  echo ""
  log_step "F. Pi Agent Configuration"
  log_dim "pi not installed — section skipped (install via scripts/03d_pi.sh, or pass --skip-pi)"
elif [ "$RUN_PI" = true ]; then
  echo ""
  log_step "F. Pi Agent Configuration"

  PI_DIR="$HOME/.pi/agent"
  PI_CONFIG="$PI_DIR/models.json"

  echo ""
  log_info "F1. Pi binary"
  check_binary_installed pi
  # The .env credential record: written by 03d after minting/reuse
  if [ -n "${PI_VIRTUAL_KEY:-}" ]; then
    pass "PI_VIRTUAL_KEY recorded in .env"
  else
    warn "PI_VIRTUAL_KEY not recorded in .env — re-run scripts/03d_pi.sh to record it"
  fi

  echo ""
  log_info "F2. Config file"
  if [ -f "$PI_CONFIG" ]; then
    pass "models.json exists: $PI_CONFIG"
    if jq -e . "$PI_CONFIG" >/dev/null 2>&1; then
      pass "Config parses as valid JSON"
    else
      fail "Config is not valid JSON"
    fi
    check_perms_600 "Config file" "$PI_CONFIG"
  else
    fail "models.json not found in $PI_DIR"
  fi

  echo ""
  log_info "F3. Provider configuration"
  # The check list — single source for both paths (see B3).
  F3_CHECKS=(
    "providers.LiteLLM.baseUrl points to LiteLLM proxy" '.providers.LiteLLM.baseUrl == "http://127.0.0.1:4000/v1"'
    "providers.LiteLLM.apiKey set (starts with sk-)" '(.providers.LiteLLM.apiKey // "" | startswith("sk-"))'
    "providers.LiteLLM.api equals openai-completions" '.providers.LiteLLM.api == "openai-completions"'
    "providers.LiteLLM.models covers the catalog" ".providers.LiteLLM.models | length >= $MODEL_COUNT"
  )
  if [ -f "$PI_CONFIG" ] && jq -e . "$PI_CONFIG" >/dev/null 2>&1; then
    check_jq "$(cat "$PI_CONFIG")" "${F3_CHECKS[@]}"
    PI_API_KEY=$(jq -r '.providers.LiteLLM.apiKey // empty' "$PI_CONFIG" 2>/dev/null || true)

    # Per-model capability declarations (generated by 03d from the catalog —
    # a stale models.json passes the wiring checks but lies about what the
    # models can do; input from VISION_MODELS, reasoning from REASONING_MODELS)
    for model_entry in "${MODELS[@]}"; do
      IFS=':' read -r pi_model _ <<< "$model_entry"
      pi_expected_input='["text"]'
      for v in "${VISION_MODELS[@]}"; do [ "$v" = "$pi_model" ] && pi_expected_input='["text", "image"]' && break; done
      if jq -e --arg m "$pi_model" --argjson exp "$pi_expected_input" \
          '.providers.LiteLLM.models[] | select(.id == $m) | (.input == $exp)' "$PI_CONFIG" >/dev/null 2>&1; then
        pass "pi $pi_model: input $pi_expected_input (matches catalog)"
      else
        fail "pi $pi_model: input declaration wrong (expected $pi_expected_input) — re-run scripts/03d_pi.sh"
      fi
      pi_expected_reasoning=false
      for r in "${REASONING_MODELS[@]}"; do [ "$r" = "$pi_model" ] && pi_expected_reasoning=true && break; done
      if jq -e --arg m "$pi_model" --argjson exp "$pi_expected_reasoning" \
          '.providers.LiteLLM.models[] | select(.id == $m) | (.reasoning == $exp)' "$PI_CONFIG" >/dev/null 2>&1; then
        pass "pi $pi_model: reasoning $pi_expected_reasoning (matches catalog)"
      else
        fail "pi $pi_model: reasoning declaration wrong (expected $pi_expected_reasoning) — re-run scripts/03d_pi.sh"
      fi
      if jq -e --arg m "$pi_model" \
          '.providers.LiteLLM.models[] | select(.id == $m) | (((.cost.input? // 0) > 0) and ((.cost.output? // 0) > 0) and ((.cost.cacheWrite? // 1) == 0))' "$PI_CONFIG" >/dev/null 2>&1; then
        pass "pi $pi_model: cost block present (USD/M tokens, cacheWrite 0)"
      else
        fail "pi $pi_model: cost block missing or wrong — re-run scripts/03d_pi.sh"
      fi
    done
  else
    # Absent config: the count derives from the same list — the provider
    # pairs + the per-model declaration checks (3 per model, from the
    # catalog) that also cannot run without models.json. The settings
    # checks (F3b) still run — they need only settings.json.
    fail_n $(( ${#F3_CHECKS[@]} / 2 + 3 * MODEL_COUNT )) "No Pi config file — skipping $(( ${#F3_CHECKS[@]} / 2 + 3 * MODEL_COUNT )) provider + declaration checks"
    PI_API_KEY=""
  fi

  # settings.json: the deployment-correctness keys (03d writes them; pi's
  # medium thinking default 400s every glm request on MaaS)
  echo ""
  log_info "F3b. pi settings.json"
  PI_SETTINGS="$PI_DIR/settings.json"
  if [ -f "$PI_SETTINGS" ]; then
    PI_DEF_MODEL=$(jq -r '.defaultModel // empty' "$PI_SETTINGS" 2>/dev/null || true)
    PI_DEF_MODEL_OK=false
    if [ -n "$PI_DEF_MODEL" ]; then
      for model_entry in "${MODELS[@]}"; do
        [ "${model_entry%%:*}" = "$PI_DEF_MODEL" ] && PI_DEF_MODEL_OK=true && break
      done
    fi
    if [ "$PI_DEF_MODEL_OK" = true ]; then
      pass "pi settings defaultModel is a catalog model ($PI_DEF_MODEL)"
    else
      fail "pi settings defaultModel '$PI_DEF_MODEL' is not a catalog model — re-run scripts/03d_pi.sh"
    fi
    PI_THINK=$(jq -r '.defaultThinkingLevel // empty' "$PI_SETTINGS" 2>/dev/null || true)
    if [ "$PI_THINK" = "high" ]; then
      pass "pi settings defaultThinkingLevel high (MaaS rejects pi's medium default)"
    else
      fail "pi settings defaultThinkingLevel '$PI_THINK' (expected high) — re-run scripts/03d_pi.sh"
    fi
  else
    warn "pi settings.json not found — re-run scripts/03d_pi.sh"
  fi

  echo ""
  log_info "F4. Inference smoke test"
  if [ "$DRY_RUN" = true ]; then
    skip "Inference smoke test"
  elif [ -n "${PI_API_KEY:-}" ]; then
    SMOKE_MODEL="deepseek-v4.1-flash-1214"
    if curl -sf -m 30 "$LITELLM_URL/v1/chat/completions" \
        --config - \
        -H "Content-Type: application/json" \
        -d "{\"model\":\"$SMOKE_MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"ok\"}],\"max_tokens\":1}" >/dev/null 2>&1 <<CURLCFG; then
header = "Authorization: Bearer $PI_API_KEY"
CURLCFG
      pass "Inference smoke test: $SMOKE_MODEL responded"
    else
      fail "Inference smoke test: $SMOKE_MODEL did not respond"
    fi
  else
    skip "Inference smoke test (no API key found)"
  fi

  echo ""
fi

# ════════════════════════════════════════════════════════════════════════════
# SECTION G: Cross-tool Key Isolation
# ════════════════════════════════════════════════════════════════════════════
# G reads every coding tool's config, so it is in scope only when at least one
# tool section is enabled — it does not run under --litellm-only. With the
# auto-skip semantics, an enabled-but-absent tool skips its section; G also
# requires at least one ENABLED tool to be INSTALLED (otherwise every check
# would pass vacuously over zero keys).
G_TOOLS_INSTALLED=0
{ [ "$RUN_OPENCODE" = true ]    && command -v opencode &>/dev/null && G_TOOLS_INSTALLED=$((G_TOOLS_INSTALLED + 1)); } || true
{ [ "$RUN_CODEX" = true ]       && command -v codex &>/dev/null    && G_TOOLS_INSTALLED=$((G_TOOLS_INSTALLED + 1)); } || true
{ [ "$RUN_CLAUDE_CODE" = true ] && command -v claude &>/dev/null   && G_TOOLS_INSTALLED=$((G_TOOLS_INSTALLED + 1)); } || true
{ [ "$RUN_PI" = true ]          && command -v pi &>/dev/null       && G_TOOLS_INSTALLED=$((G_TOOLS_INSTALLED + 1)); } || true
G_SECTIONS_ENABLED=false
if [ "$RUN_OPENCODE" = true ] || [ "$RUN_CODEX" = true ] || [ "$RUN_CLAUDE_CODE" = true ] || [ "$RUN_PI" = true ]; then
  G_SECTIONS_ENABLED=true
fi
if [ "$G_SECTIONS_ENABLED" = false ]; then
  skip "G. Cross-tool key isolation (no coding-tool sections enabled)"
elif [ "$G_TOOLS_INSTALLED" -eq 0 ]; then
  skip "G. Cross-tool key isolation (no coding tools installed)"
else
  log_step "G. Cross-tool key isolation"

  echo ""
  log_info "G1. Virtual key uniqueness"
  declare -A VK_TOOLS=()
  OC_KEY=""
  CODEX_KEY=""
  CLAUDE_KEY=""
  PI_VKEY=""

  if [ -f "$HOME/.config/opencode/opencode.json" ]; then
    OC_KEY=$(strip_jsonc "$HOME/.config/opencode/opencode.json" 2>/dev/null | jq -r '.provider.LiteLLM.options.apiKey // empty' 2>/dev/null || true)
    [ -n "$OC_KEY" ] && VK_TOOLS["$OC_KEY"]="${VK_TOOLS[$OC_KEY]:-}opencode,"
  fi
  if [ -f "$HOME/.codex/.env" ]; then
    CODEX_KEY=$(sed -n 's/^LITELLM_CODEX_API_KEY=\(.*\)/\1/p' "$HOME/.codex/.env" 2>/dev/null || true)
    [ -n "$CODEX_KEY" ] && VK_TOOLS["$CODEX_KEY"]="${VK_TOOLS[$CODEX_KEY]:-}codex,"
  fi
  if [ -f "$HOME/.claude/settings.json" ]; then
    CLAUDE_KEY=$(jq -r '.env.ANTHROPIC_AUTH_TOKEN // .env.ANTHROPIC_API_KEY // empty' "$HOME/.claude/settings.json" 2>/dev/null || true)
    [ -n "$CLAUDE_KEY" ] && VK_TOOLS["$CLAUDE_KEY"]="${VK_TOOLS[$CLAUDE_KEY]:-}claude,"
  fi
  if [ -f "$HOME/.pi/agent/models.json" ]; then
    PI_VKEY=$(jq -r '.providers.LiteLLM.apiKey // empty' "$HOME/.pi/agent/models.json" 2>/dev/null || true)
    [ -n "$PI_VKEY" ] && VK_TOOLS["$PI_VKEY"]="${VK_TOOLS[$PI_VKEY]:-}pi,"
  fi

  SHARED_FOUND=false
  for key in "${!VK_TOOLS[@]}"; do
    TOOLS="${VK_TOOLS[$key]}"
    # Each tool name is appended with a trailing comma separator. A key used
    # by more than one tool produces a string with multiple comma-separated
    # entries (e.g. "opencode,codex,"). Count the separators to detect sharing.
    TOOL_COUNT=$(awk -F',' '{print NF-1}' <<< "$TOOLS")
    if [ "$TOOL_COUNT" -gt 1 ]; then
      fail "Virtual key $(mask_key "$key") shared by: ${TOOLS%,} (should be unique per tool)"
      SHARED_FOUND=true
    fi
  done
  [ "$SHARED_FOUND" = false ] && pass "All tool virtual keys are unique"

  echo ""
  log_info "G2. Virtual key aliases"
  if [ "$DRY_RUN" = true ]; then
    skip "Virtual key alias check"
  elif [ -n "${LITELLM_MASTER_KEY:-}" ]; then
    declare -A EXPECTED_ALIASES=()
    [ -n "$OC_KEY" ] && EXPECTED_ALIASES["$OC_KEY"]="opencode"
    [ -n "$CODEX_KEY" ] && EXPECTED_ALIASES["$CODEX_KEY"]="codex"
    [ -n "$CLAUDE_KEY" ] && EXPECTED_ALIASES["$CLAUDE_KEY"]="claude-code"
    [ -n "$PI_VKEY" ] && EXPECTED_ALIASES["$PI_VKEY"]="pi"
    for vk in "${!EXPECTED_ALIASES[@]}"; do
      EXPECTED="${EXPECTED_ALIASES[$vk]}"
      KEY_INFO=$(curl -sf -m 10 --config - 2>/dev/null <<CURLCFG || true
url = "$LITELLM_URL/key/info?key=$vk"
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
)
      ACTUAL_ALIAS=$(printf '%s' "$KEY_INFO" | jq -r '.info.key_alias // empty' 2>/dev/null || true)
      if [ "$ACTUAL_ALIAS" = "$EXPECTED" ]; then
        pass "$EXPECTED virtual key alias: correct"
      else
        warn "$EXPECTED virtual key alias: '$ACTUAL_ALIAS' (expected '$EXPECTED')"
      fi
    done
  else
    skip "Virtual key alias check (LITELLM_MASTER_KEY not set)"
  fi

  # ── G3: .env credential-record consistency ──
  # The .env record must match what the tool actually uses; a mismatch
  # means a re-mint happened without re-recording (or a manual edit).
  echo ""
  log_info "G3. .env credential-record consistency"
  COMPARED=0
  MISMATCHED=0
  if [ -n "${OPENCODE_VIRTUAL_KEY:-}" ] && [ -n "$OC_KEY" ]; then
    COMPARED=$((COMPARED + 1))
    if [ "$OPENCODE_VIRTUAL_KEY" != "$OC_KEY" ]; then
      fail "opencode: .env key ≠ tool config key — re-run scripts/03a_opencode.sh"
      MISMATCHED=$((MISMATCHED + 1))
    fi
  fi
  if [ -n "${CODEX_VIRTUAL_KEY:-}" ] && [ -n "$CODEX_KEY" ]; then
    COMPARED=$((COMPARED + 1))
    if [ "$CODEX_VIRTUAL_KEY" != "$CODEX_KEY" ]; then
      fail "codex: .env key ≠ tool config key — re-run scripts/03b_codex.sh"
      MISMATCHED=$((MISMATCHED + 1))
    fi
  fi
  if [ -n "${CLAUDE_CODE_VIRTUAL_KEY:-}" ] && [ -n "$CLAUDE_KEY" ]; then
    COMPARED=$((COMPARED + 1))
    if [ "$CLAUDE_CODE_VIRTUAL_KEY" != "$CLAUDE_KEY" ]; then
      fail "claude: .env key ≠ tool config key — re-run scripts/03c_claude_code.sh"
      MISMATCHED=$((MISMATCHED + 1))
    fi
  fi
  if [ -n "${PI_VIRTUAL_KEY:-}" ] && [ -n "$PI_VKEY" ]; then
    COMPARED=$((COMPARED + 1))
    if [ "$PI_VIRTUAL_KEY" != "$PI_VKEY" ]; then
      fail "pi: .env key ≠ tool config key — re-run scripts/03d_pi.sh"
      MISMATCHED=$((MISMATCHED + 1))
    fi
  fi
  if [ "$COMPARED" -gt 0 ] && [ "$MISMATCHED" -eq 0 ]; then
    pass "All .env virtual key records match their tool configs ($COMPARED compared)"
  elif [ "$COMPARED" -eq 0 ]; then
    skip "No .env virtual key records to compare (re-run the 03x scripts to record)"
  fi

  echo ""
fi

# ════════════════════════════════════════════════════════════════════════════
# SECTION H: Agent tool bundles (companion skill, REA, drawio)
# ════════════════════════════════════════════════════════════════════════════
if [ "$RUN_BUNDLES" = true ]; then
  log_step "H. Agent tool bundles"

  H_TOOLS=""
  [ "$RUN_OPENCODE" = true ]    && command -v opencode &>/dev/null && H_TOOLS+="opencode "
  [ "$RUN_CODEX" = true ]       && command -v codex &>/dev/null    && H_TOOLS+="codex "
  [ "$RUN_CLAUDE_CODE" = true ] && command -v claude &>/dev/null   && H_TOOLS+="claude "
  [ "$RUN_PI" = true ]          && command -v pi &>/dev/null       && H_TOOLS+="pi "

  if [ -z "$H_TOOLS" ]; then
    skip "H. Agent tool bundles (no coding agents installed)"
  else
    # ── H1. Node runtime used by MCP registrations ──
    # Extract the node path baked into an actual registration rather than
    # `command -v node`, which inside bootstrap resolves to the too-old
    # pi-managed node. Fall back to PATH node only when no registration exists.
    echo ""
    log_info "H1. Node runtime for MCP registrations"
    H_NODE=""
    H_NODE_FROM_REG=false
    if [ -f "$HOME/.config/opencode/opencode.json" ]; then
      H_NODE=$(strip_jsonc "$HOME/.config/opencode/opencode.json" 2>/dev/null | jq -r '(.mcp.servers.drawio.command[0] // .mcp.servers.rea.command[0] // empty) | select(endswith("/node"))' 2>/dev/null || true)
    fi
    if [ -z "$H_NODE" ] && [ -f "$HOME/.codex/config.toml" ]; then
      H_NODE=$(grep -oE 'command[[:space:]]*=[[:space:]]*"[^"]*/node"' "$HOME/.codex/config.toml" 2>/dev/null | sed 's/.*"\(.*\)"/\1/' | head -1 || true)
    fi
    if [ -z "$H_NODE" ] && [ -f "$HOME/.claude.json" ]; then
      H_NODE=$(jq -r '(.mcpServers.drawio.command // .mcpServers.rea.command // empty) | select(endswith("/node"))' "$HOME/.claude.json" 2>/dev/null || true)
    fi
    if [ -z "$H_NODE" ] && [ -f "$HOME/.pi/agent/mcp.json" ]; then
      H_NODE=$(jq -r '(.mcpServers.drawio.command // .mcpServers.rea.command // empty) | select(endswith("/node"))' "$HOME/.pi/agent/mcp.json" 2>/dev/null || true)
    fi
    if [ -n "$H_NODE" ]; then
      H_NODE_FROM_REG=true
    else
      H_NODE=$(command -v node 2>/dev/null || true)
      [ -n "$H_NODE" ] && log_dim "No MCP registration found — falling back to PATH node"
    fi
    if [ -n "$H_NODE" ] && [ -x "$H_NODE" ]; then
      H_NODE_VER=$("$H_NODE" --version 2>/dev/null | sed 's/^v//' | tr -d '[:space:]' || true)
      if version_ge "$H_NODE_VER" "$NODE_MCP_MIN_VERSION"; then
        pass "MCP runtime node $H_NODE_VER >= $NODE_MCP_MIN_VERSION ($H_NODE)"
      elif [ "$H_NODE_FROM_REG" = true ]; then
        fail "MCP runtime node $H_NODE_VER < $NODE_MCP_MIN_VERSION ($H_NODE)"
      else
        warn "No node-based MCP registration found — PATH node $H_NODE_VER not gated"
      fi
    elif [ -n "$H_NODE" ]; then
      if [ "$H_NODE_FROM_REG" = true ]; then
        fail "MCP runtime node path not executable: $H_NODE"
      else
        warn "No MCP registration found — PATH node not executable: $H_NODE"
      fi
    else
      warn "No Node runtime found for MCP registrations"
    fi

    # ── H2. REA bundle ──
    echo ""
    log_info "H2. REA bundle (reverse-engineering MCP + skill)"
    REA_PRESENT=false
    command -v rea &>/dev/null && REA_PRESENT=true
    for tool in $H_TOOLS; do
      if "mcp_verify_$tool" rea 2>/dev/null; then REA_PRESENT=true; fi
    done
    if [ "$REA_PRESENT" = false ]; then
      # Lean-all default: absent bundles are the normal state — a note, not
      # a warning (matching H4's companion-skill pattern).
      pass "REA bundle not installed (optional — install via 04_skills_mcps.sh)"
    else
      if command -v rea &>/dev/null; then
        # Launch rea the way its registrations do (explicit node, not the
        # shebang): a too-old PATH node (pi's) makes `rea --version` read
        # '' while the agents still work — the pinned-node launch reads
        # the true version.
        REA_V=$(rea_reported_version)
        if [ "$REA_V" = "$REA_AGENTS_VERSION" ]; then
          pass "rea-agents $REA_V (pinned $REA_AGENTS_VERSION)"
        elif [ -z "$REA_V" ]; then
          fail "rea-agents version undetectable — rea not runnable via any resolved node (the registrations pin their own node — re-run scripts/04_skills_mcps.sh)"
        else
          fail "rea-agents version '$REA_V' != pinned $REA_AGENTS_VERSION"
        fi
      else
        fail "REA bundle registration present but 'rea' binary not found"
      fi
      for tool in $H_TOOLS; do
        # Bundles are per-tool optional (user directive 2026-12-15): a tool
        # with no registration is a deliberate lean install, not a failure.
        # A registered tool must carry the skill (bundle consistency).
        if "mcp_verify_$tool" rea 2>/dev/null; then
          pass "REA MCP registered ($tool)"
          # REA installs its skill per-client only for claude; opencode/codex/pi
          # read the shared cross-agent dir (~/.agents/skills). Either counts —
          # except claude, which does not read the shared dir.
          REA_SKILL_DIR=$(bundle_dest_dir "$tool" reverse-engineer-anything 2>/dev/null || true)
          H_REA_SKILL_OK=false
          [ -n "$REA_SKILL_DIR" ] && [ -f "$REA_SKILL_DIR/SKILL.md" ] && H_REA_SKILL_OK=true
          if [ "$H_REA_SKILL_OK" = false ] && [ "$tool" != "claude" ] &&
             [ -f "$HOME/.agents/skills/reverse-engineer-anything/SKILL.md" ]; then
            H_REA_SKILL_OK=true
          fi
          if [ "$H_REA_SKILL_OK" = true ]; then
            pass "REA skill present ($tool)"
          else
            fail "REA MCP registered but skill missing ($tool) — reinstall via 04_skills_mcps.sh"
          fi
        else
          pass "REA MCP not registered ($tool) (optional per-tool — install via 04_skills_mcps.sh)"
        fi
      done
    fi

    # ── H3. drawio bundle ──
    echo ""
    log_info "H3. drawio bundle (@drawio/mcp MCP + skill)"
    DRAWIO_PRESENT=false
    for tool in $H_TOOLS; do
      if "mcp_verify_$tool" drawio 2>/dev/null; then DRAWIO_PRESENT=true; fi
    done
    if [ "$DRAWIO_PRESENT" = false ]; then
      pass "drawio bundle not installed (optional — install via 04_skills_mcps.sh)"
    else
      for tool in $H_TOOLS; do
        # Per-tool optional (user directive 2026-12-15): unregistered = lean.
        if "mcp_verify_$tool" drawio 2>/dev/null; then
          pass "drawio MCP registered ($tool)"
          DRAWIO_SKILL_DIR=$(bundle_dest_dir "$tool" drawio 2>/dev/null || true)
          if [ -n "$DRAWIO_SKILL_DIR" ] && [ -f "$DRAWIO_SKILL_DIR/SKILL.md" ]; then
            pass "drawio skill SKILL.md present ($tool)"
          else
            fail "drawio skill SKILL.md missing ($tool)"
          fi
          if [ -n "$DRAWIO_SKILL_DIR" ] && [ -f "$DRAWIO_SKILL_DIR/scripts/find-shapes.js" ]; then
            pass "drawio skill find-shapes.js present ($tool)"
          else
            fail "drawio skill find-shapes.js missing ($tool)"
          fi
        else
          pass "drawio MCP not registered ($tool) (optional per-tool — install via 04_skills_mcps.sh)"
        fi
      done
    fi

    # ── H4. Companion skill presence per tool ──
    # Per-tool optional (user directive 2026-12-15): each tool's presence
    # or absence is a deliberate choice made via 04_skills_mcps.sh.
    echo ""
    log_info "H4. Companion skill presence"
    for tool in $H_TOOLS; do
      if "skill_exists_$tool" 2>/dev/null; then
        pass "Companion skill present ($tool)"
      else
        pass "Companion skill not installed ($tool) (optional per-tool — install via 04_skills_mcps.sh)"
      fi
    done

    # ── H5. Config permissions (600) for registration-bearing configs ──
    echo ""
    log_info "H5. MCP config permissions"
    # Kept inline (not check_perms_600): output appends a ": ~/path" suffix per file.
    for f in "$HOME/.config/opencode/opencode.json" "$HOME/.codex/config.toml" "$HOME/.claude.json" "$HOME/.pi/agent/mcp.json"; do
      [ -f "$f" ] || continue
      PERMS=$(file_perms "$f")
      if [ "$PERMS" = "600" ]; then
        pass "Config permissions 600: ${f/#$HOME/~}"
      else
        warn "Config permissions $PERMS (expected 600): ${f/#$HOME/~}"
      fi
    done

    # ── H6. TOML parse check (~/.codex/config.toml) ──
    echo ""
    log_info "H6. Codex config TOML parse"
    if command -v codex &>/dev/null && [ -f "$HOME/.codex/config.toml" ]; then
      if mcp_toml_parse_ok "$HOME/.codex/config.toml"; then
        pass "~/.codex/config.toml parses as valid TOML"
      else
        fail "~/.codex/config.toml is not valid TOML"
      fi
      for name in rea drawio; do
        if mcp_verify_codex "$name" 2>/dev/null; then
          CNT=$(mcp_toml_count_header "$HOME/.codex/config.toml" "$name")
          if [ "$CNT" = "1" ]; then
            pass "codex [mcp_servers.$name] header appears exactly once"
          else
            fail "codex [mcp_servers.$name] header appears $CNT times (expected 1)"
          fi
        fi
      done
    else
      skip "Codex config TOML parse (codex not installed or no config)"
    fi

    # ── H7. REA doctor (our clients' registrations; engines warn-only) ──
    # `rea doctor --json` exits 1 whenever healthy:false — the NORMAL state on
    # engine-less machines and when unmanaged clients (vscode, copilot_cli)
    # exist. Parse the JSON regardless of rc; judge only the clients we manage.
    echo ""
    log_info "H7. REA doctor"
    if [ "$DRY_RUN" = true ]; then
      skip "REA doctor (dry-run)"
    elif command -v rea &>/dev/null; then
      # rea doctor compares each registered command against the CURRENT
      # shell's node/rea resolution, so a doctor run from a different PATH
      # (e.g. a user-local node shadowing the system node 04 registered
      # with) reports false "stale" verdicts. Judge in the environment the
      # registrations were written for: prepend the registered node's dir
      # (resolved in H1) for the doctor call.
      if [ -n "${H_NODE:-}" ] && [ -x "$H_NODE" ]; then
        H_DOC=$(timeout 120 env PATH="$(dirname "$H_NODE"):$PATH" rea doctor --json 2>/dev/null) && H_DOC_RC=0 || H_DOC_RC=$?
      else
        H_DOC=$(timeout 120 rea doctor --json 2>/dev/null) && H_DOC_RC=0 || H_DOC_RC=$?
      fi
      if [ -z "$H_DOC" ] || ! printf '%s' "$H_DOC" | jq -e . >/dev/null 2>&1; then
        warn "rea doctor did not return parseable diagnostics (rc=$H_DOC_RC)"
      else
        H_ENG=$(printf '%s' "$H_DOC" | jq -r 'tostring' 2>/dev/null | grep -oiE '(ghidra|ida|jadx|kuna|missing_analysis_engine)' || true)
        if [ -n "$H_ENG" ]; then
          pass "rea doctor: optional analysis engines not installed (normal — bring your own)"
        else
          pass "rea doctor: no missing optional engines reported"
        fi
        # Registration states for installed tools only (tool → REA client id).
        H_BAD=""
        for H_TOOL in $H_TOOLS; do
          case "$H_TOOL" in
            opencode) H_CID="opencode" ;;
            codex)    H_CID="codex" ;;
            claude)   H_CID="claude_code" ;;
            pi)       H_CID="pi" ;;
            *) continue ;;
          esac
          H_STATE=$(printf '%s' "$H_DOC" | jq -r --arg c "$H_CID" \
            '[.identity.registrations[]? | select(.client == $c)][0].state // "absent"' 2>/dev/null)
          # "absent"/"missing" = the tool carries no REA registration
          # (per-tool optional, user directive 2026-12-15) — not a
          # misalignment. Any other non-aligned state (stale, broken) fails.
          if [ "$H_STATE" != "aligned" ] && [ "$H_STATE" != "absent" ] &&
             [ "$H_STATE" != "missing" ]; then
            H_BAD="$H_BAD $H_CID($H_STATE)"
          fi
        done
        if [ -n "$H_BAD" ]; then
          fail "rea doctor: registration not aligned:$H_BAD"
        else
          pass "rea doctor: registrations aligned for managed tools"
        fi
      fi
    else
      skip "REA doctor (rea not installed)"
    fi

    echo ""
  fi
else
  skip "H. Agent tool bundles (bundles skipped)"
fi

# ── Summary ──
TOTAL=$((PASS + FAIL + WARN))
echo ""
printf '%b' "${C_YELLOW}══════════════════════════════════════════════════════${C_RESET}\n"
printf '%b' "Results: ${C_GREEN}$PASS passed${C_RESET}, ${C_RED}$FAIL failed${C_RESET}, ${C_YELLOW}$WARN warnings${C_RESET} out of $TOTAL checks\n"
if [ "$FAIL" -gt 0 ]; then
  printf '%b' "${C_RED}VALIDATION FAILED — $FAIL check(s) did not pass${C_RESET}\n"
  exit 1
else
  printf '%b' "${C_GREEN}VALIDATION PASSED${C_RESET}\n"
  exit 0
fi
