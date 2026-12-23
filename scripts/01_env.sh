#!/usr/bin/env bash
set -euo pipefail
umask 077  # .env holds secrets — deny group/world access to the temp file during write

# ─── 01_env.sh — Environment & secrets (pipeline step 01, core) ───────────────
#
# Domain:        Environment & secrets
# Order:         01 (first — everything needs .env)
# Optional:      no (core, always runs)
# Description:   Generate/update .env with immutable secrets, Huawei MaaS API
#                keys, and endpoint URLs. For each secret, prompts to use an
#                auto-generated value or enter a custom one (non-interactive
#                defaults to auto). Collects the MaaS key from the
#                HUAWEI_MAAS_API_KEY env var or an interactive prompt.
#                Configures git hooks to block committing secrets.
# Inputs:        HUAWEI_MAAS_API_KEY (env var or prompt),
#                --force (regenerate secrets)
# Outputs:       .env (chmod 600), git hooks configured
# Standalone:    yes — ./scripts/01_env.sh
# ──────────────────────────────────────────────────────────────────────────────

# ── Resolve project root ──
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_EXAMPLE="$PROJECT_DIR/configs/.env.template"
ENV_FILE="$PROJECT_DIR/.env"

# ── Cleanup trap for temp file (R5) ──
# Signal traps exit → EXIT trap fires → tmp file cleaned up exactly once.
trap 'rm -f "$ENV_FILE.tmp" 2>/dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ── Helpers ──
source "$SCRIPT_DIR/helpers/prereqs.sh"
source "$SCRIPT_DIR/helpers/common.sh"
source "$SCRIPT_DIR/helpers/keys.sh"

generate_secret() { python3 -c 'import secrets; print(secrets.token_urlsafe(32))'; }
generate_master_key() { echo "sk-$(generate_secret)"; }

# ── Parse args ──
FORCE=false
DRY_RUN=false
for arg in "$@"; do
  case "$arg" in
    --force)    FORCE=true ;;
    --dry-run)  DRY_RUN=true ;;
    *) log_error "Usage: $0 [--force] [--dry-run]"; exit 1 ;;
  esac
done

log_step "Step 01 — Environment & secrets"
[ "$DRY_RUN" = true ] && log_warn "DRY RUN — no changes will be made"

# ── Prerequisites (system-level) ──
# Dry-run must be side-effect-free: never install packages (mirrors 02/03x).
if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping prerequisite installs"
else
  prereq_ensure_apt "python3" python3 python3 "python3 is needed for .env generation and secret creation"
  prereq_ensure_apt "git"     git     git     "git is needed for repository operations"
fi

# ── Check env template exists ──
if [ ! -f "$ENV_EXAMPLE" ]; then
  log_error "$ENV_EXAMPLE not found."
  exit 1
fi

# ── Read existing secrets to preserve (idempotent) ──
EXISTING_MASTER_KEY=""
EXISTING_SALT_KEY=""
EXISTING_DB_PASSWORD=""
EXISTING_GRAFANA_PASSWORD=""
EXISTING_PROM_RETENTION=""
EXISTING_MAAS_BASE=""
EXISTING_MAAS_ANTHROPIC_BASE=""
EXISTING_BIND_ADDRESS=""
EXISTING_MAAS_KEY=""
EXISTING_UI_USERNAME=""
EXISTING_UI_PASSWORD=""
EXISTING_OPENCODE_VK=""
EXISTING_CODEX_VK=""
EXISTING_CLAUDE_VK=""
EXISTING_PI_VK=""
if [ -f "$ENV_FILE" ]; then
  EXISTING_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_SALT_KEY="$(sed -n 's/^LITELLM_SALT_KEY="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_DB_PASSWORD="$(sed -n 's/^DB_PASSWORD="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_GRAFANA_PASSWORD="$(sed -n 's/^GRAFANA_ADMIN_PASSWORD="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_PROM_RETENTION="$(sed -n 's/^PROMETHEUS_RETENTION="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_MAAS_BASE="$(sed -n 's/^HUAWEI_MAAS_API_BASE="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_MAAS_ANTHROPIC_BASE="$(sed -n 's/^HUAWEI_MAAS_ANTHROPIC_API_BASE="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_BIND_ADDRESS="$(sed -n 's/^BIND_ADDRESS="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_MAAS_KEY="$(sed -n 's/^HUAWEI_MAAS_API_KEY="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_UI_USERNAME="$(sed -n 's/^LITELLM_UI_USERNAME="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_UI_PASSWORD="$(sed -n 's/^LITELLM_UI_PASSWORD="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_OPENCODE_VK="$(sed -n 's/^OPENCODE_VIRTUAL_KEY="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_CODEX_VK="$(sed -n 's/^CODEX_VIRTUAL_KEY="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_CLAUDE_VK="$(sed -n 's/^CLAUDE_CODE_VIRTUAL_KEY="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
  EXISTING_PI_VK="$(sed -n 's/^PI_VIRTUAL_KEY="*\([^"]*\).*/\1/p' "$ENV_FILE" 2>/dev/null || true)"
fi

# ── Generate / preserve secrets ──
# Immutable secrets are preserved on re-run (changing them breaks existing
# deployments). --force regenerates all (for key rotation) — except
# DB_PASSWORD when the postgres volume exists (kept; see the volume guard).
# For fresh installs or --force, prompt for each: auto-generated or custom.

IS_FRESH=true
[ -f "$ENV_FILE" ] && [ "$FORCE" != true ] && IS_FRESH=false

# Auto-generate defaults
AUTO_MASTER_KEY="$(generate_master_key)"
AUTO_SALT_KEY="$(generate_secret)"
AUTO_DB_PASSWORD="$(generate_secret)"
AUTO_GRAFANA_PASSWORD="$(generate_secret)"
AUTO_PROM_RETENTION="30d"
MAAS_API_BASE="https://api-ap-southeast-1.modelarts-maas.com/openai/v1"
MAAS_ANTHROPIC_BASE="https://api-ap-southeast-1.modelarts-maas.com/anthropic"
BIND_ADDRESS="127.0.0.1"

# The postgres volume keeps its first-init password: never generate a new
# DB_PASSWORD while one exists (the fresh value could never authenticate —
# the update-path failure where LiteLLM stays permanently unhealthy). This
# covers every road: missing from an existing .env, --force, and a fresh
# install over a stale volume from a previous install.
if [ -z "$EXISTING_DB_PASSWORD" ]; then
  if command -v docker >/dev/null 2>&1 && ! docker volume ls -q >/dev/null 2>&1; then
    log_warn "Docker daemon unreachable — could not check for an existing postgres volume."
  fi
  if docker volume ls -q 2>/dev/null | grep -qx litellm_postgres_data; then
    log_error "DB_PASSWORD is not set, but the postgres volume litellm_postgres_data exists."
    log_dim "  The volume keeps the password it was first initialized with — a newly generated one can never authenticate."
    log_dim "  Restore DB_PASSWORD from your previous .env (check .env backups), or re-initialize the volume (loses virtual keys and usage history):"
    log_dim "    docker compose down && docker volume rm litellm_postgres_data"
    exit 1
  fi
fi

if [ "$IS_FRESH" = false ]; then
  # Per-secret preserve-or-regenerate. The previous all-or-nothing logic
  # (any missing secret flipped IS_FRESH and regenerated ALL of them)
  # silently rotated DB_PASSWORD against an existing postgres volume —
  # the volume keeps its first-init password, so the proxy could never
  # authenticate again and the stack stayed permanently unhealthy.
  REGENERATED=()
  if [ -n "$EXISTING_MASTER_KEY" ]; then MASTER_KEY="$EXISTING_MASTER_KEY"; else MASTER_KEY="$AUTO_MASTER_KEY"; REGENERATED+=(LITELLM_MASTER_KEY); fi
  if [ -n "$EXISTING_SALT_KEY" ]; then SALT_KEY="$EXISTING_SALT_KEY"; else SALT_KEY="$AUTO_SALT_KEY"; REGENERATED+=(LITELLM_SALT_KEY); fi
  if [ -n "$EXISTING_GRAFANA_PASSWORD" ]; then GRAFANA_PASSWORD="$EXISTING_GRAFANA_PASSWORD"; else GRAFANA_PASSWORD="$AUTO_GRAFANA_PASSWORD"; REGENERATED+=(GRAFANA_ADMIN_PASSWORD); fi
  if [ -n "$EXISTING_PROM_RETENTION" ]; then PROM_RETENTION="$EXISTING_PROM_RETENTION"; else PROM_RETENTION="$AUTO_PROM_RETENTION"; REGENERATED+=(PROMETHEUS_RETENTION); fi
  if [ -n "$EXISTING_DB_PASSWORD" ]; then
    DB_PASSWORD="$EXISTING_DB_PASSWORD"
  else
    DB_PASSWORD="$AUTO_DB_PASSWORD"
    REGENERATED+=(DB_PASSWORD)
  fi
  if [ ${#REGENERATED[@]} -gt 0 ]; then
    log_warn "Missing secret(s) auto-regenerated: ${REGENERATED[*]}"
    if printf '%s\n' "${REGENERATED[@]}" | grep -qx LITELLM_SALT_KEY; then
      log_dim "  LITELLM_SALT_KEY rotation may invalidate existing virtual keys — re-run tool installs to re-mint if auth fails."
    fi
  else
    log_ok "Preserving existing secrets (idempotent). Use --force to regenerate."
  fi
fi

# Preserve MaaS base URLs from existing .env if present (R1: always, not just when IS_FRESH=false)
[ -n "$EXISTING_MAAS_BASE" ] && MAAS_API_BASE="$EXISTING_MAAS_BASE"
[ -n "$EXISTING_MAAS_ANTHROPIC_BASE" ] && MAAS_ANTHROPIC_BASE="$EXISTING_MAAS_ANTHROPIC_BASE"
[ -n "$EXISTING_BIND_ADDRESS" ] && BIND_ADDRESS="$EXISTING_BIND_ADDRESS"

# LiteLLM Admin UI credentials: optional record of the DB-backed admin
# account (created once via /user/update; the login username is the email).
# Preserve from existing .env when present; otherwise write the template
# placeholders. --force does NOT regenerate these — the DB account is
# unaffected by secret rotation, and a regenerated value would desync the
# record from the DB hash.
UI_USERNAME="${EXISTING_UI_USERNAME:-admin@localhost.dev}"
UI_PASSWORD="${EXISTING_UI_PASSWORD:-change-me-strong-password}"
if [ -f "$ENV_FILE" ] && [ -z "$EXISTING_UI_USERNAME" ] && [ -z "$EXISTING_UI_PASSWORD" ]; then
  log_dim "LITELLM_UI_USERNAME/LITELLM_UI_PASSWORD not found in existing .env — writing template placeholders"
fi

# Coding-tool virtual keys: minted by 03a-03d, recorded here (the single
# credential record). 01_env never generates them — it preserves whatever
# the 03x scripts recorded; empty until the tools are installed.
OPENCODE_VK="${EXISTING_OPENCODE_VK:-}"
CODEX_VK="${EXISTING_CODEX_VK:-}"
CLAUDE_VK="${EXISTING_CLAUDE_VK:-}"
PI_VK="${EXISTING_PI_VK:-}"
# .env double-quoted values cannot embed a double quote; the sed reads above
# would silently truncate one (desyncing the UI record from the DB hash, or
# rotating DB_PASSWORD into a value the postgres volume would reject).
# Detect it on the raw .env line (the sed capture has already lost the quote).
if [ -f "$ENV_FILE" ]; then
  for ui_var in LITELLM_UI_USERNAME LITELLM_UI_PASSWORD DB_PASSWORD; do
    ui_raw="$(grep -E "^${ui_var}=" "$ENV_FILE" 2>/dev/null | head -1 || true)"
    ui_quotes=$(( $(printf '%s' "$ui_raw" | tr -cd '"' | wc -c) ))
    if [ "$ui_quotes" -ne 0 ] && [ "$ui_quotes" -ne 2 ]; then
      log_error "${ui_var} in .env contains an embedded double quote — .env cannot store it safely."
      if [ "$ui_var" = "DB_PASSWORD" ]; then
        log_dim "  Change DB_PASSWORD to a value without double quotes (alphanumeric, - and _)."
      else
        log_dim "  Change the account password via /user/update (avoid double quotes), then update the record in .env."
      fi
      exit 1
    fi
  done
fi

if [ "$IS_FRESH" = true ]; then
  # Fresh install or --force — prompt for each secret
  if [ "$FORCE" = true ] && [ -f "$ENV_FILE" ]; then
    log_warn "Regenerating all secrets (--force). Existing virtual keys will be invalidated."
  fi

  if [ "${AUTO_YES:-false}" = true ] || [ "$DRY_RUN" = true ]; then
    # Non-interactive: use auto-generated defaults
    log_step "Secret configuration"
    MASTER_KEY="$AUTO_MASTER_KEY"
    SALT_KEY="$AUTO_SALT_KEY"
    DB_PASSWORD="$AUTO_DB_PASSWORD"
    GRAFANA_PASSWORD="$AUTO_GRAFANA_PASSWORD"
    PROM_RETENTION="$AUTO_PROM_RETENTION"
    log_ok "Using auto-generated secrets (non-interactive mode)"
  else
    log_step "Secret configuration"
    log_dim "For each secret, choose auto-generated or enter a custom value."
    echo ""

    MASTER_KEY=$(prompt_password "LITELLM_MASTER_KEY (proxy auth)" "$AUTO_MASTER_KEY" "sk-")
    echo ""
    SALT_KEY=$(prompt_password "LITELLM_SALT_KEY (virtual key signing)" "$AUTO_SALT_KEY")
    echo ""
    DB_PASSWORD=$(prompt_password "DB_PASSWORD (PostgreSQL)" "$AUTO_DB_PASSWORD")
    if [[ "$DB_PASSWORD" == *[@:/#]* ]]; then
      log_error "DB_PASSWORD contains URL-special characters (@, :, /, #)."
      log_dim "  These break the DATABASE_URL connection string."
      log_dim "  Use only alphanumeric and -_ characters."
      exit 1
    fi
    echo ""
    GRAFANA_PASSWORD=$(prompt_password "GRAFANA_ADMIN_PASSWORD" "$AUTO_GRAFANA_PASSWORD")

    echo ""
    PROM_RETENTION=$(prompt_password "PROMETHEUS_RETENTION (e.g. 30d, 14d, 7d)" "$AUTO_PROM_RETENTION")
  fi
fi

# --force regenerates secrets on request, but rotating DB_PASSWORD against an
# existing postgres volume can never work (the volume keeps its first-init
# password) — keep the existing value instead of bricking the stack. Runs
# after the fresh/--force prompt block so it has the final say.
if [ "$IS_FRESH" = true ] && [ "$FORCE" = true ] && [ -n "$EXISTING_DB_PASSWORD" ] \
  && docker volume ls -q 2>/dev/null | grep -qx litellm_postgres_data; then
  DB_PASSWORD="$EXISTING_DB_PASSWORD"
  log_warn "--force: keeping existing DB_PASSWORD (postgres volume litellm_postgres_data keeps its first-init password; a new one could never authenticate)"
fi

# ── Collect MaaS API key (env var or prompt) ──
log_step "Huawei MaaS API key"

MAAS_API_KEY="${HUAWEI_MAAS_API_KEY:-}"
if [ -n "$MAAS_API_KEY" ]; then
  log_ok "HUAWEI_MAAS_API_KEY set from environment"
elif [ -n "$EXISTING_MAAS_KEY" ]; then
  MAAS_API_KEY="$EXISTING_MAAS_KEY"
  log_ok "HUAWEI_MAAS_API_KEY preserved from existing .env"
elif [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: would require a Huawei MaaS API key (env var, existing .env, or interactive prompt)"
  MAAS_API_KEY="sk-dryrun-placeholder"
elif [ "${AUTO_YES:-false}" = true ]; then
  log_error "HUAWEI_MAAS_API_KEY is required. Set it as an env var (HUAWEI_MAAS_API_KEY=...) or run interactively to be prompted."
  exit 1
elif is_interactive; then
  while true; do
    echo ""
    MAAS_API_KEY=$(prompt_input "Enter Huawei MaaS API key ($MAAS_API_BASE)" "")
    if [ -z "$MAAS_API_KEY" ]; then
      log_warn "Key cannot be empty. Please try again."
      continue
    fi
    log_info "Validating key..."
    validate_maas_key "$MAAS_API_KEY" "$MAAS_API_BASE" && rc=0 || rc=$?
    case $rc in
      0) log_ok "Key validated."; break ;;
      1) log_warn "Key rejected by MaaS API (invalid). Please try again."; continue ;;
      2) log_warn "Cannot reach MaaS endpoint (may be transient). Accepting key."; break ;;
    esac
  done
else
  log_error "HUAWEI_MAAS_API_KEY is required. Set it as an env var or run interactively."
  exit 1
fi

# ── Validate ──
ERRORS=0
if [[ ! "$MASTER_KEY" == sk-* ]]; then
  log_error "LITELLM_MASTER_KEY must start with 'sk-'."
  ERRORS=$((ERRORS + 1))
fi
if [ -z "$MAAS_API_KEY" ]; then
  log_error "HUAWEI_MAAS_API_KEY is required."
  ERRORS=$((ERRORS + 1))
fi
if [[ "$MAAS_API_KEY" == *"change-me"* ]] || [[ "$MAAS_API_KEY" == *"xxx"* ]]; then
  log_error "HUAWEI_MAAS_API_KEY still has a placeholder value."
  ERRORS=$((ERRORS + 1))
fi
if [[ ! "$PROM_RETENTION" =~ ^([0-9]+)([dhw])$ ]]; then
  log_error "PROMETHEUS_RETENTION must be a Prometheus duration like 30d, 14d, 7d. Got: $PROM_RETENTION"
  ERRORS=$((ERRORS + 1))
fi
if [ "$ERRORS" -gt 0 ]; then
  echo ""
  log_error "Validation failed with $ERRORS error(s)."
  exit 1
fi

# ── Write .env ──
# Dry-run: preview and stop — no temp file, no write, no git hooks.
if [ "$DRY_RUN" = true ]; then
  echo ""
  log_ok "Dry-run: would write $ENV_FILE (chmod 600) and configure git hooks"
  log_dim "  Secrets: $([ "$IS_FRESH" = true ] && echo 'freshly generated' || echo 'preserved from existing .env')"
  log_dim "  Virtual-key records: $([ -f "$ENV_FILE" ] && echo 'preserved' || echo 'empty until the 03x scripts run')"
  exit 0
fi

# Validate secrets don't contain newlines (would corrupt heredoc)
for secret_var in MASTER_KEY SALT_KEY DB_PASSWORD UI_USERNAME UI_PASSWORD; do
  if [[ "${!secret_var}" == *$'\n'* ]]; then
    log_error "$secret_var contains a newline character — cannot write to .env safely."
    exit 1
  fi
done

cat > "$ENV_FILE.tmp" <<EOF
# ── LiteLLM Gateway ──────────────────────────────
LITELLM_MASTER_KEY="${MASTER_KEY}"
LITELLM_SALT_KEY="${SALT_KEY}"
# LiteLLM Admin UI login (DB-backed account; set once via /user/update; username is the email)
LITELLM_UI_USERNAME="${UI_USERNAME}"
LITELLM_UI_PASSWORD="${UI_PASSWORD}"

# ── PostgreSQL ───────────────────────────────────
DB_PASSWORD="${DB_PASSWORD}"

# ── Grafana ──────────────────────────────────────
GRAFANA_ADMIN_PASSWORD="${GRAFANA_PASSWORD}"

# ── Prometheus ───────────────────────────────────
PROMETHEUS_RETENTION="${PROM_RETENTION}"

# ── Huawei MaaS ──────────────────────────────────
HUAWEI_MAAS_API_KEY="${MAAS_API_KEY}"
HUAWEI_MAAS_API_BASE="${MAAS_API_BASE}"

# ── MaaS Anthropic Endpoint ───────────────────────
HUAWEI_MAAS_ANTHROPIC_API_BASE="${MAAS_ANTHROPIC_BASE}"

# ── Coding Tools (virtual keys) ──────────────────
# Minted by 03a-03d, recorded here (the single credential record)
OPENCODE_VIRTUAL_KEY="${OPENCODE_VK}"
CODEX_VIRTUAL_KEY="${CODEX_VK}"
CLAUDE_CODE_VIRTUAL_KEY="${CLAUDE_VK}"
PI_VIRTUAL_KEY="${PI_VK}"

# ── Bind Address ──────────────────────────────────
# 127.0.0.1 = localhost only (default, secure). 0.0.0.0 = all interfaces (remote access).
BIND_ADDRESS="${BIND_ADDRESS}"
EOF

# Preserve unknown vars and user comments from existing .env (avoid silent
# data loss on re-run). Script-generated section headers ("# ──") and the
# BIND_ADDRESS hint are excluded — they are rewritten fresh above — so
# carrying them through would duplicate them on every re-run. The LiteLLM
# UI comment lines are excluded for the same reason (the heredoc rewrites
# them); their prefixes must stay identical to the heredoc text and to the
# pre-1.35.5 template wording, or rewording resurrects the shuffle-to-tail.
if [ -f "$ENV_FILE" ]; then
  unknown_vars=$(grep -vE '^(# ──|# 127\.0\.0\.1 = localhost only|# Minted by 03a-03d|$|LITELLM_MASTER_KEY=|LITELLM_SALT_KEY=|DB_PASSWORD=|GRAFANA_ADMIN_PASSWORD=|PROMETHEUS_RETENTION=|HUAWEI_MAAS_API_KEY=|HUAWEI_MAAS_API_KEY_COUNT=|HUAWEI_MAAS_API_KEY_[0-9]+=|HUAWEI_MAAS_API_BASE=|HUAWEI_MAAS_ANTHROPIC_API_BASE=|LITELLM_UI_USERNAME=|LITELLM_UI_PASSWORD=|OPENCODE_VIRTUAL_KEY=|CODEX_VIRTUAL_KEY=|CLAUDE_CODE_VIRTUAL_KEY=|PI_VIRTUAL_KEY=|# LiteLLM Admin UI login|# disabled; the master key|# authoritative; this records|BIND_ADDRESS=)' "$ENV_FILE" 2>/dev/null || true)
  if [ -n "$unknown_vars" ]; then
    echo "" >> "$ENV_FILE.tmp"
    echo "# ── Custom variables & comments (preserved from previous .env) ──" >> "$ENV_FILE.tmp"
    echo "$unknown_vars" >> "$ENV_FILE.tmp"
  fi
fi

chmod 600 "$ENV_FILE.tmp"
mv "$ENV_FILE.tmp" "$ENV_FILE"
trap - EXIT INT TERM

# ── Configure git hooks (prevent committing secrets) ──
if [ -d "$PROJECT_DIR/.githooks" ]; then
  CURRENT_HOOKS=$(git -C "$PROJECT_DIR" config --local core.hooksPath 2>/dev/null || true)
  if [ "$CURRENT_HOOKS" != ".githooks" ]; then
    git -C "$PROJECT_DIR" config core.hooksPath .githooks
    log_ok "Git hooks configured (.githooks/pre-commit blocks .env and secrets)"
  fi
fi

# ── Warn if --force was used ──
if [ "$FORCE" = true ]; then
  echo ""
  log_warn "Secrets were regenerated (--force; DB_PASSWORD kept if the postgres volume exists). Restart Docker to apply:"
  log_dim "docker compose up -d"
  log_dim "Existing virtual keys are invalidated — re-run tool installs to mint new ones."
fi

# ── Summary ──
echo ""
log_ok ".env written: $ENV_FILE (chmod 600)"
echo ""
printf "  ${C_DIM}%-22s${C_RESET} %s\n" "HUAWEI_MAAS_API_KEY" "$(mask_key "$MAAS_API_KEY")"
printf "  ${C_DIM}%-22s${C_RESET} %s\n" "LITELLM_MASTER_KEY" "$(mask_key "$MASTER_KEY")"
printf "  ${C_DIM}%-22s${C_RESET} %s\n" "PROMETHEUS_RETENTION" "${PROM_RETENTION}"
printf "  ${C_DIM}%-22s${C_RESET} %s\n" "BIND_ADDRESS" "${BIND_ADDRESS}"
if [ "$UI_PASSWORD" = "change-me-strong-password" ]; then
  printf "  ${C_DIM}%-22s${C_RESET} %s\n" "LITELLM_UI_PASSWORD" "placeholder — create the admin via /user/update, then record it in .env"
fi
