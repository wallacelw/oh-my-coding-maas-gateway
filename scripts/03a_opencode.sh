#!/usr/bin/env bash
set -euo pipefail
umask 077  # written configs hold API keys — deny group/world access

# ─── 03a_opencode.sh — opencode tool (pipeline step 03a, optional) ──────────────
#
# Domain:        opencode + oh-my-opencode-slim plugin
# Order:         03a (after LiteLLM proxy is live)
# Optional:      yes (runs only if opencode is in the selection)
# Description:   Install the opencode binary, the oh-my-opencode-slim plugin
#                (2 presets, 8 agents), mint a LiteLLM virtual key (alias
#                "opencode"), and write opencode.json + slim config pointing
#                to the LiteLLM proxy.
# Inputs:        .env (LITELLM_MASTER_KEY, HUAWEI_MAAS_API_KEY), --virtual-key,
#                --dry-run
# Outputs:       ~/.config/opencode/opencode.json,
#                ~/.config/opencode/oh-my-opencode-slim.json
# Standalone:    yes — ./scripts/03a_opencode.sh
# ──────────────────────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OPENCODE_DIR="$HOME/.config/opencode"
OPENCODE_CONFIG="$OPENCODE_DIR/opencode.json"

# Single source of truth for the slim plugin version. Substituted into the
# $schema URL of oh-my-opencode-slim.json.template and into the installer
# command; slim's own installer owns the `plugins` entry it writes into
# opencode.json (the v2 template carries no plugin pin), so SLIM_VERSION is
# the only value that matters.
SLIM_VERSION="3.0.8"
OPENCODE_INSTALL_URL="https://opencode.ai/v2/install"
CURL_TIMEOUT=15

source "$SCRIPT_DIR/helpers/prereqs.sh"
source "$SCRIPT_DIR/helpers/common.sh"
source "$SCRIPT_DIR/helpers/keys.sh"
# OPENCODE_MIN_VERSION (the opencode binary floor) lives in versions.sh.
source "$SCRIPT_DIR/helpers/versions.sh"
source_env "$PROJECT_DIR"

# ── Parse args ──
VIRTUAL_KEY=""
DRY_RUN=false
for arg in "$@"; do
  case "$arg" in
    --virtual-key=*) VIRTUAL_KEY="${arg#--virtual-key=}" ;;
    --dry-run)       DRY_RUN=true ;;
    *) log_error "Unknown flag: $arg"; exit 1 ;;
  esac
done

log_step "Step 03a — opencode + oh-my-opencode-slim"
[ "$DRY_RUN" = true ] && log_warn "DRY RUN — no changes will be made"

# ── 1. Check prerequisites ──
log_info "Checking prerequisites..."
if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping prerequisite installs"
else
  prereq_ensure_apt "curl" curl curl "curl is needed to download opencode and plugin assets"
  prereq_ensure_apt "jq"   jq   jq   "jq is needed to parse opencode config JSON"
  prereq_ensure_bun "bun is the JavaScript runtime that opencode executes on"
fi

if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping LiteLLM proxy check"
elif curl -sf -m $CURL_TIMEOUT "http://127.0.0.1:4000/health/liveliness" &>/dev/null; then
  log_ok "LiteLLM proxy: reachable"
else
  log_error "LiteLLM proxy not reachable at http://127.0.0.1:4000. Start it first."
  exit 1
fi

# ── 2. Install / upgrade opencode (v2) ──
# Compare the installed version against OPENCODE_MIN_VERSION (slim's
# engines.opencode floor): skip when already new enough, upgrade when older,
# install when absent. The curl installer auto-selects the AVX2/baseline
# binary variant and adds ~/.opencode/bin to PATH.
log_info "Checking opencode version..."

# version_ge A B → succeeds when A >= B (both dotted numeric versions).
version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]; }

OPENCODE_VER=""
if command -v opencode &>/dev/null; then
  OPENCODE_VER=$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
fi

NEED_INSTALL=false
if [ -z "$OPENCODE_VER" ]; then
  if command -v opencode &>/dev/null; then
    log_warn "opencode installed but version undeterminable — reinstalling"
  else
    log_info "opencode not found — installing"
  fi
  NEED_INSTALL=true
elif version_ge "$OPENCODE_VER" "$OPENCODE_MIN_VERSION"; then
  log_ok "opencode v${OPENCODE_VER} already installed (>= ${OPENCODE_MIN_VERSION}) — skipping"
else
  log_info "opencode v${OPENCODE_VER} is below required ${OPENCODE_MIN_VERSION} — upgrading"
  NEED_INSTALL=true
fi

if [ "$NEED_INSTALL" = true ]; then
  if [ "$DRY_RUN" = true ]; then
    log_info "Would run: curl -fsSL $OPENCODE_INSTALL_URL | bash"
  else
    TMPFILE=$(mktemp /tmp/opencode_install.XXXXXX.sh)
    trap 'rm -f "$TMPFILE"' EXIT
    if curl -fsSL --max-time 30 "$OPENCODE_INSTALL_URL" -o "$TMPFILE"; then
      run_filtered "opencode:installer" bash "$TMPFILE"
      # opencode installer adds to .bashrc but not current shell
      [ -d "$HOME/.opencode/bin" ] && export PATH="$HOME/.opencode/bin:$PATH"
      hash -r 2>/dev/null || true
      log_ok "Installed: $(opencode --version 2>/dev/null || echo 'unknown')"
    else
      log_error "Failed to download opencode install script."
      rm -f "$TMPFILE"; exit 1
    fi
    rm -f "$TMPFILE"
    trap - EXIT

    # Assert the binary we will actually run satisfies the floor.
    ACTUAL_VER=$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
    if [ -z "$ACTUAL_VER" ] || ! version_ge "$ACTUAL_VER" "$OPENCODE_MIN_VERSION"; then
      log_error "opencode ${ACTUAL_VER:-<unknown>} is below required ${OPENCODE_MIN_VERSION} after install."
      log_error "Another opencode binary may precede ~/.opencode/bin on PATH — remove it or reorder PATH, then re-run."
      exit 1
    fi
    log_ok "opencode v${ACTUAL_VER} satisfies floor ${OPENCODE_MIN_VERSION}"
  fi
fi

# ── 2b. Clean up legacy opencode env exports from ~/.bashrc ──
# v1 appended two marker+export blocks (built-in websearch / EXA, and slim v3
# background subagents). v2 drops both (websearch is config-driven; background
# subagents are native), so remove exactly those two-line marker+export groups
# that earlier 03a runs wrote. Idempotent: a no-op once they are gone.
if [ "$DRY_RUN" = false ] && [ -f "$HOME/.bashrc" ]; then
  if grep -qE '^[[:space:]]*# Enable (opencode built-in websearch \(EXA\)|slim v3 background orchestration)' "$HOME/.bashrc" 2>/dev/null; then
    BASHRC_TMP=$(mktemp "$HOME/.bashrc.03a.XXXXXX")
    trap 'rm -f "$BASHRC_TMP"' EXIT
    awk '
      BEGIN { skip = 0 }
      /^[[:space:]]*# Enable opencode built-in websearch \(EXA\) for custom providers[[:space:]]*$/ { skip = 1; next }
      /^[[:space:]]*# Enable slim v3 background orchestration \(opencode v1 host\)[[:space:]]*$/ { skip = 1; next }
      skip == 1 && /^[[:space:]]*export OPENCODE_/ { skip = 0; next }
      { skip = 0; print }
    ' "$HOME/.bashrc" > "$BASHRC_TMP"
    if ! cmp -s "$HOME/.bashrc" "$BASHRC_TMP"; then
      cat "$BASHRC_TMP" > "$HOME/.bashrc"
      log_ok "Removed legacy opencode env exports from ~/.bashrc"
    fi
    rm -f "$BASHRC_TMP"
    trap - EXIT
  fi
fi

# ── 3. Acquire virtual key (idempotent) ──
log_info "Configuring LiteLLM virtual key..."

# Try to reuse existing key from current opencode config (fast, local)
if [ -z "$VIRTUAL_KEY" ] && [ -f "$OPENCODE_CONFIG" ]; then
  EXISTING_KEY=$(strip_jsonc "$OPENCODE_CONFIG" | jq -r '.provider.LiteLLM.options.apiKey // empty' 2>/dev/null || true)
  if [ -n "$EXISTING_KEY" ] && [[ "$EXISTING_KEY" == sk-* ]]; then
    if [ "$DRY_RUN" = true ]; then
      VIRTUAL_KEY="$EXISTING_KEY"
    elif retry_curl -sf -m $CURL_TIMEOUT "http://127.0.0.1:4000/v1/chat/completions" \
         --config - \
         -H "Content-Type: application/json" \
         -d '{"model":"deepseek-v4.1-flash-1017","messages":[{"role":"user","content":"ok"}],"max_tokens":1}' <<CURLCFG; then
header = "Authorization: Bearer $EXISTING_KEY"
CURLCFG
      log_ok "Existing virtual key is valid. Reusing: $(mask_key "$EXISTING_KEY")"
      VIRTUAL_KEY="$EXISTING_KEY"
    else
      log_warn "Existing virtual key is invalid or expired. Minting new key."
    fi
  fi
fi

if [ -z "$VIRTUAL_KEY" ]; then
  if [ "$DRY_RUN" = true ]; then
    log_dim "Would mint key (alias=opencode, unlimited budget)"
    VIRTUAL_KEY="sk-dryrun-placeholder"
  else
    resolve_master_key "$PROJECT_DIR" || exit 1
    VIRTUAL_KEY=$(mint_or_reuse_key "opencode" --no-budget)
    if [ -z "$VIRTUAL_KEY" ] || [[ "$VIRTUAL_KEY" != sk-* ]]; then
      log_error "Failed to mint virtual key."
      exit 1
    fi
    log_ok "Virtual key: $(mask_key "$VIRTUAL_KEY")"
  fi
fi

# ── 4. Write opencode.json ──
log_info "Writing opencode config..."
if [ "$DRY_RUN" = true ]; then
  log_info "Would write: $OPENCODE_CONFIG"
  log_info "Would run: bunx oh-my-opencode-slim@${SLIM_VERSION} install --no-tui"
  log_info "Would write: $OPENCODE_DIR/oh-my-opencode-slim.json"
  log_info "Dry run complete — no changes made"
  exit 0
fi

mkdir -p "$OPENCODE_DIR"

# Huawei MaaS API key for the direct provider (from .env, already sourced)
HUAWEI_MAAS_API_KEY="${HUAWEI_MAAS_API_KEY:-}"
if [ -z "$HUAWEI_MAAS_API_KEY" ] && is_interactive && [ "${AUTO_YES:-false}" != true ]; then
  HUAWEI_MAAS_API_KEY=$(prompt_input "Huawei MaaS API key (or press Enter to skip direct provider)" "")
fi

# v2 template carries no plugin pin — slim's own installer adds the `plugins`
# entry after this write. Render it as-is (jq only injects the provider keys).
TEMPLATE="$PROJECT_DIR/configs/opencode/opencode.json.template"

if [ -z "$HUAWEI_MAAS_API_KEY" ] || [ "$HUAWEI_MAAS_API_KEY" = "<HUAWEI_MAAS_API_KEY>" ]; then
  log_warn "No Huawei MaaS API key provided — omitting Huawei-MaaS direct provider"
  NEW_CONFIG=$(jq --arg vk "$VIRTUAL_KEY" \
    '.provider.LiteLLM.options.apiKey = $vk | del(.provider["Huawei-MaaS"])' \
    "$TEMPLATE")
else
  NEW_CONFIG=$(jq --arg vk "$VIRTUAL_KEY" --arg mk "$HUAWEI_MAAS_API_KEY" \
    '.provider.LiteLLM.options.apiKey = $vk |
     .provider["Huawei-MaaS"].options.apiKey = $mk' \
    "$TEMPLATE")
fi

if [ -z "$NEW_CONFIG" ] || ! echo "$NEW_CONFIG" | jq -e . >/dev/null 2>&1; then
  log_error "Failed to generate opencode config from template."
  exit 1
fi

# Preserve external registrations already in the existing config:
#   • .mcp.servers — MCP servers written by 04_skills_mcps (REA, drawio, or
#     user-added). A legacy v1 config stores them directly under .mcp; migrate
#     those entries into .mcp.servers (same object shape — {type:"local",
#     command:[...]} — mapping enabled→disabled) and drop the legacy key.
#   • .plugins — the oh-my-opencode-slim entry the plugin installer writes.
# Merging BEFORE the unchanged comparison keeps a no-change re-run a true no-op.
if [ -f "$OPENCODE_CONFIG" ]; then
  EXISTING_CLEAN=$(strip_jsonc "$OPENCODE_CONFIG" 2>/dev/null || echo '{}')

  # Existing v2 servers + any legacy v1 entries (migrated to the v2 shape).
  EXISTING_SERVERS=$(printf '%s' "$EXISTING_CLEAN" | jq -c '
    (if ((.mcp // {}) | type) == "object" then (.mcp // {}) else {} end) as $m
    | ($m.servers // {}) as $v2
    | ($m | del(.servers)
        | with_entries(.value = (
            if (.value | type) == "object" and (.value | has("enabled"))
              then (.value | .disabled = (.enabled | not) | del(.enabled))
              else .value
            end
          ))
      ) as $legacy
    | ($legacy + $v2)
  ' 2>/dev/null || echo '{}')

  EXISTING_PLUGINS=$(printf '%s' "$EXISTING_CLEAN" | jq -c 'if (.plugins != null and (.plugins | length) > 0) then .plugins else empty end' 2>/dev/null || true)

  if [ "$EXISTING_SERVERS" != "{}" ] || [ -n "$EXISTING_PLUGINS" ]; then
    MERGED_CONFIG=$(printf '%s' "$NEW_CONFIG" | jq \
      --argjson servers "$EXISTING_SERVERS" \
      --argjson plugins "${EXISTING_PLUGINS:-null}" \
      'if ($servers | type) == "object" and ($servers | length) > 0
         then .mcp = ((.mcp // {}) + {servers: $servers})
         else . end
       | if $plugins != null and .plugins == null then .plugins = $plugins else . end')
    if [ -n "$MERGED_CONFIG" ] && echo "$MERGED_CONFIG" | jq -e . >/dev/null 2>&1; then
      NEW_CONFIG="$MERGED_CONFIG"
    fi
  fi
fi

if [ -f "$OPENCODE_CONFIG" ]; then
  if [ "$NEW_CONFIG" = "$(cat "$OPENCODE_CONFIG")" ]; then
    log_dim "Config unchanged — skipping write"
    # Fix permissions even when content unchanged (external installers
    # may rewrite this file with looser permissions)
    if [ "$(stat -c '%a' "$OPENCODE_CONFIG" 2>/dev/null)" != "600" ]; then
      chmod 600 "$OPENCODE_CONFIG"
      log_ok "Fixed permissions: $OPENCODE_CONFIG (600)"
    fi
  else
    backup_with_prune "$OPENCODE_CONFIG" >/dev/null
    echo "$NEW_CONFIG" > "$OPENCODE_CONFIG"
    chmod 600 "$OPENCODE_CONFIG"
    log_ok "Updated: $OPENCODE_CONFIG (backup saved)"
  fi
else
  echo "$NEW_CONFIG" > "$OPENCODE_CONFIG"
  chmod 600 "$OPENCODE_CONFIG"
  log_ok "Written: $OPENCODE_CONFIG"
fi

# ── 5. Install oh-my-opencode-slim plugin ──
log_info "Installing oh-my-opencode-slim plugin (v${SLIM_VERSION})..."
# Detect the installed slim version: prefer the $schema pin our slim config
# carries (oh-my-opencode-slim@X.Y.Z); fall back to the npm cache marker dir for
# fresh configs that are not on disk yet. Skip only on an exact match — an
# older/absent install re-runs the installer.
SLIM_CONFIG="$OPENCODE_DIR/oh-my-opencode-slim.json"
INSTALLED_SLIM=""
if [ -f "$SLIM_CONFIG" ]; then
  INSTALLED_SLIM=$(sed -n 's/.*oh-my-opencode-slim@\([0-9][0-9.]*\).*/\1/p' "$SLIM_CONFIG" | head -1)
fi
if [ -z "$INSTALLED_SLIM" ] && [ -d "$HOME/.cache/opencode/npm/oh-my-opencode-slim@${SLIM_VERSION}" ]; then
  INSTALLED_SLIM="$SLIM_VERSION"
fi

if [ "$INSTALLED_SLIM" = "$SLIM_VERSION" ]; then
  log_ok "Plugin v${SLIM_VERSION} already installed — skipping"
elif [ "$DRY_RUN" = true ]; then
  log_info "Would run: bunx oh-my-opencode-slim@${SLIM_VERSION} install --no-tui"
else
  run_filtered "slim" bunx "oh-my-opencode-slim@${SLIM_VERSION}" install --no-tui
  log_ok "Plugin installed."
fi

# ── 6. Write oh-my-opencode-slim.json ──
log_info "Writing oh-my-opencode-slim config..."
SLIM_CONFIG="$OPENCODE_DIR/oh-my-opencode-slim.json"
SLIM_TEMPLATE="$PROJECT_DIR/configs/opencode/oh-my-opencode-slim.json.template"
NEW_SLIM=$(sed "s|oh-my-opencode-slim@[0-9.]*|oh-my-opencode-slim@${SLIM_VERSION}|" "$SLIM_TEMPLATE")

if [ -z "$NEW_SLIM" ] || ! echo "$NEW_SLIM" | jq -e . >/dev/null 2>&1; then
  log_error "Failed to read slim template."
  exit 1
fi

if [ -f "$SLIM_CONFIG" ]; then
  if [ "$NEW_SLIM" = "$(cat "$SLIM_CONFIG")" ]; then
    log_dim "Config unchanged — skipping write"
    # Fix permissions even when content unchanged (external installers
    # may rewrite this file with looser permissions)
    if [ "$(stat -c '%a' "$SLIM_CONFIG" 2>/dev/null)" != "600" ]; then
      chmod 600 "$SLIM_CONFIG"
      log_ok "Fixed permissions: $SLIM_CONFIG (600)"
    fi
  else
    backup_with_prune "$SLIM_CONFIG" >/dev/null
    echo "$NEW_SLIM" > "$SLIM_CONFIG"
    chmod 600 "$SLIM_CONFIG"
    log_ok "Updated: $SLIM_CONFIG (backup saved)"
  fi
else
  echo "$NEW_SLIM" > "$SLIM_CONFIG"
  chmod 600 "$SLIM_CONFIG"
  log_ok "Written: $SLIM_CONFIG"
fi

echo ""
log_step "opencode installation complete"
log_dim "Preset: LiteLLM-Default — glm-5.3 orchestrator/oracle + council alpha/beta, deepseek-v4.1-flash-1017 for all other agents"
