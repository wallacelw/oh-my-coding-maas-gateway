#!/usr/bin/env bash
set -euo pipefail
umask 077  # written configs hold API keys — deny group/world access

# ─── 03b_codex.sh — Codex CLI tool (pipeline step 03b, optional) ────────────────
#
# Domain:        Codex CLI
# Order:         03b (after LiteLLM proxy is live)
# Optional:      yes (runs only if codex is in the selection)
# Description:   Install the OpenAI Codex CLI, mint a LiteLLM virtual key
#                (alias "codex"), and write ~/.codex/config.toml (custom
#                litellm_proxy provider, wire_api=responses) + model_catalog.json
#                + .env with the API key. Codex uses the Responses API, bridged
#                to Chat Completions by LiteLLM.
# Inputs:        .env (LITELLM_MASTER_KEY), --virtual-key, --dry-run
# Outputs:       ~/.codex/config.toml, ~/.codex/model_catalog.json, ~/.codex/.env
# Standalone:    yes — ./scripts/03b_codex.sh
# ──────────────────────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CODEX_DIR="$HOME/.codex"
CODEX_CONFIG="$CODEX_DIR/config.toml"
LITELLM_URL="http://127.0.0.1:4000"
CURL_TIMEOUT=15

source "$SCRIPT_DIR/helpers/prereqs.sh"
source "$SCRIPT_DIR/helpers/common.sh"
source "$SCRIPT_DIR/helpers/keys.sh"
# CODEX_VERSION (the homologated pin) lives in versions.sh.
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
# --virtual-key is the one unvalidated credential input — reject a
# malformed key at input time rather than recording a typo into the
# tool config and .env.
if [ -n "$VIRTUAL_KEY" ] && [[ "$VIRTUAL_KEY" != sk-* ]]; then
  log_error "--virtual-key must start with sk- (got: $(mask_key "$VIRTUAL_KEY"))"
  exit 1
fi

log_step "Step 03b — Codex CLI"
[ "$DRY_RUN" = true ] && log_warn "DRY RUN — no changes will be made"

# ── 1. Check prerequisites ──
log_info "Checking prerequisites..."
if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping prerequisite installs"
else
  prereq_ensure_apt "curl" curl curl "curl is needed to download Codex CLI"
  prereq_ensure_npm "Node.js + npm are needed to install and run Codex CLI"
  prereq_ensure_apt "jq" jq jq "jq is needed to parse Codex config JSON"
  prereq_ensure_apt "bubblewrap" bwrap bubblewrap "bubblewrap provides sandboxing for Codex CLI execution"
fi

if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping LiteLLM proxy check"
elif curl -sf -m $CURL_TIMEOUT "$LITELLM_URL/health/liveliness" &>/dev/null; then
  log_ok "LiteLLM proxy: reachable"
else
  log_error "LiteLLM proxy not reachable at $LITELLM_URL. Start it first."
  exit 1
fi

# ── 2. Install Codex CLI ──
log_info "Installing Codex CLI..."
if ! command -v codex &>/dev/null; then
  if [ "$DRY_RUN" = true ]; then
    log_info "Would run: npm install -g @openai/codex@$CODEX_VERSION (the homologated pin)"
  else
    npm_install_global "@openai/codex@$CODEX_VERSION"
    log_ok "Installed: $(codex --version 2>/dev/null || echo 'unknown')"
  fi
else
  log_ok "Already installed: $(codex --version 2>/dev/null || echo 'unknown')"
fi

# ── 3. Acquire virtual key (idempotent) ──
log_info "Configuring LiteLLM virtual key..."

# Candidate 1: the .env credential record (CODEX_VIRTUAL_KEY) — .env
# first, the tool config as fallback, mint last (the credential record).
if [ -z "$VIRTUAL_KEY" ] && [ -n "${CODEX_VIRTUAL_KEY:-}" ] && [[ "${CODEX_VIRTUAL_KEY}" == sk-* ]]; then
  if [ "$DRY_RUN" = true ]; then
    VIRTUAL_KEY="$CODEX_VIRTUAL_KEY"
    log_ok "Using virtual key from .env: $(mask_key "$VIRTUAL_KEY")"
  elif retry_curl -sf -m $CURL_TIMEOUT "$LITELLM_URL/v1/responses" \
       --config - \
       -H "Content-Type: application/json" \
       -d '{"model":"deepseek-v4.1-flash-1017","input":"ok"}' <<CURLCFG; then
header = "Authorization: Bearer $CODEX_VIRTUAL_KEY"
CURLCFG
    log_ok "Virtual key from .env is valid. Reusing: $(mask_key "$CODEX_VIRTUAL_KEY")"
    VIRTUAL_KEY="$CODEX_VIRTUAL_KEY"
  else
    warn_vk_probe_failure "Virtual key in .env is invalid or expired. Trying the tool config / minting new."
  fi
fi

if [ -z "$VIRTUAL_KEY" ] && [ -f "$CODEX_DIR/.env" ]; then
  EXISTING_KEY=$(sed -n 's/^LITELLM_CODEX_API_KEY=\(.*\)/\1/p' "$CODEX_DIR/.env" 2>/dev/null || true)
  if [ -n "$EXISTING_KEY" ] && [[ "$EXISTING_KEY" == sk-* ]]; then
    if [ "$DRY_RUN" = true ]; then
      VIRTUAL_KEY="$EXISTING_KEY"
    elif retry_curl -sf -m $CURL_TIMEOUT "$LITELLM_URL/v1/responses" \
         --config - \
         -H "Content-Type: application/json" \
         -d '{"model":"deepseek-v4.1-flash-1017","input":"ok"}' <<CURLCFG; then
header = "Authorization: Bearer $EXISTING_KEY"
CURLCFG
      log_ok "Existing virtual key is valid. Reusing: $(mask_key "$EXISTING_KEY")"
      VIRTUAL_KEY="$EXISTING_KEY"
    else
      warn_vk_probe_failure "Existing virtual key is invalid. Minting new key."
    fi
  fi
fi

if [ -z "$VIRTUAL_KEY" ]; then
  if [ "$DRY_RUN" = true ]; then
    log_info "Would mint key (alias=codex, unlimited budget)"
    VIRTUAL_KEY="sk-dryrun-placeholder"
  else
    resolve_master_key "$PROJECT_DIR" || exit 1
    VIRTUAL_KEY=$(mint_or_reuse_key "codex" --no-budget)
    if [ -z "$VIRTUAL_KEY" ] || [[ "$VIRTUAL_KEY" != sk-* ]]; then
      log_error "Failed to mint virtual key."
      exit 1
    fi
    log_ok "Virtual key: $(mask_key "$VIRTUAL_KEY")"
  fi
fi

# Record the key in .env — the single credential record. No-op when the
# record already holds this key; never in dry-run (placeholder key).
if [ "$DRY_RUN" != true ] && [ "${CODEX_VIRTUAL_KEY:-}" != "$VIRTUAL_KEY" ]; then
  if update_env_var "$PROJECT_DIR" CODEX_VIRTUAL_KEY "$VIRTUAL_KEY"; then
    log_ok "Virtual key recorded in .env (CODEX_VIRTUAL_KEY)"
  else
    log_warn "Could not record the virtual key in .env"
  fi
fi

# ── 4. Write config.toml + model_catalog ──
log_info "Writing Codex CLI config..."
if [ "$DRY_RUN" = true ]; then
  log_info "Would write: $CODEX_CONFIG, $CODEX_DIR/model_catalog.json, $CODEX_DIR/.env"
  echo ""
  log_info "Dry run complete — no changes made"
  exit 0
fi

mkdir -p "$CODEX_DIR"

if [ -f "$CODEX_DIR/model_catalog.json" ]; then
  if cmp -s "$PROJECT_DIR/configs/codex/model_catalog.json" "$CODEX_DIR/model_catalog.json"; then
    log_info "model_catalog.json unchanged — skipping write"
  else
    backup_with_prune "$CODEX_DIR/model_catalog.json" >/dev/null
    cp "$PROJECT_DIR/configs/codex/model_catalog.json" "$CODEX_DIR/model_catalog.json"
    log_ok "Updated: $CODEX_DIR/model_catalog.json (backup saved)"
  fi
else
  cp "$PROJECT_DIR/configs/codex/model_catalog.json" "$CODEX_DIR/model_catalog.json"
  log_ok "Written: $CODEX_DIR/model_catalog.json"
fi

TEMPLATE="$PROJECT_DIR/configs/codex/config.toml.template"
NEW_CONFIG=$(sed "s|<CODEX_HOME>|$CODEX_DIR|g" "$TEMPLATE")

# Preserve any [mcp_servers.*] blocks already in the existing config (REA,
# drawio, or user-added). 04_skills_mcps writes these; regenerating from the
# template alone would otherwise wipe them. Blocks are captured between
# line-anchored `[mcp_servers.` headers (consumed until the next `[` table or
# EOF) and sentinel-wrapped `# >>> mcp:` blocks, normalized to exactly one
# blank line between blocks (matches mcp_register_codex's append form, so
# re-runs are byte-stable). Appending BEFORE the
# unchanged comparison keeps a no-change re-run a true no-op.
if [ -f "$CODEX_CONFIG" ]; then
  MCP_BLOCKS=$(awk '
    function flush(   i) {
      while (nb > 0 && buf[nb] == "") nb--
      if (nb > 0) {
        if (printed) print ""
        for (i = 1; i <= nb; i++) print buf[i]
        printed = 1
      }
      nb = 0
    }
    {
      if (in_sentinel) {
        buf[++nb] = $0
        if ($0 ~ /^# <<< mcp:/) { in_sentinel = 0; flush() }
        next
      }
      if ($0 ~ /^# >>> mcp:/) { flush(); in_sentinel = 1; buf[++nb] = $0; next }
      if (in_header) {
        if ($0 ~ /^\[/) { flush(); in_header = 0 }
        else { buf[++nb] = $0; next }
      }
      if ($0 ~ /^\[mcp_servers\./) { in_header = 1; buf[++nb] = $0; next }
      next
    }
    END { flush() }
  ' "$CODEX_CONFIG")
  if [ -n "$MCP_BLOCKS" ]; then
    NEW_CONFIG="$NEW_CONFIG"$'\n\n'"$MCP_BLOCKS"
  fi
fi

if [ -f "$CODEX_CONFIG" ]; then
  if [ "$NEW_CONFIG" = "$(cat "$CODEX_CONFIG")" ]; then
    log_info "Config unchanged — skipping write"
    # Fix permissions even when content unchanged (external tools may relax it)
    if [ "$(file_perms "$CODEX_CONFIG")" != "600" ]; then
      chmod 600 "$CODEX_CONFIG"
      log_ok "Fixed permissions: $CODEX_CONFIG (600)"
    fi
  else
    backup_with_prune "$CODEX_CONFIG" >/dev/null
    echo "$NEW_CONFIG" > "$CODEX_CONFIG"
    chmod 600 "$CODEX_CONFIG"
    log_ok "Updated: $CODEX_CONFIG (backup saved)"
  fi
else
  echo "$NEW_CONFIG" > "$CODEX_CONFIG"
  chmod 600 "$CODEX_CONFIG"
  log_ok "Written: $CODEX_CONFIG"
fi

# ── 5. Write API key to ~/.codex/.env ──
log_info "Writing API key to $CODEX_DIR/.env..."
ENV_FILE="$CODEX_DIR/.env"
NEW_ENV="LITELLM_CODEX_API_KEY=$VIRTUAL_KEY"

if [ -f "$ENV_FILE" ]; then
  if [ "$NEW_ENV" = "$(cat "$ENV_FILE")" ]; then
    log_info ".env unchanged — skipping write"
    if [ "$(file_perms "$ENV_FILE")" != "600" ]; then
      chmod 600 "$ENV_FILE"
      log_ok "Fixed permissions: $ENV_FILE (600)"
    fi
  else
    echo "$NEW_ENV" > "$ENV_FILE"
    chmod 600 "$ENV_FILE"
    log_ok "Updated: $ENV_FILE (chmod 600)"
  fi
else
  echo "$NEW_ENV" > "$ENV_FILE"
  chmod 600 "$ENV_FILE"
  log_ok "Written: $ENV_FILE (chmod 600)"
fi

echo ""
log_ok "Codex CLI installation complete"
log_info "Default model: glm-5.3"
log_info "Run: codex"
