#!/usr/bin/env bash
# keys.sh — Shared key resolution and virtual-key minting helpers
#
# Source from any script:
#   source "$(dirname "${BASH_SOURCE[0]}")/helpers/keys.sh"
#
# Requires the log_* helpers; auto-sources helpers/common.sh when log_error is
# undefined (see the guard below).
#
# Sourced by:
#   01_env.sh, 03a_opencode.sh, 03b_codex.sh, 03c_claude_code.sh, 03d_pi.sh,
#   bootstrap.sh
#
# Provides:
#   resolve_master_key <project_dir>
#       Sets LITELLM_MASTER_KEY from: env var → .env → prompt (tty) / error.
#       Returns 1 if the key cannot be obtained.
#
#   mint_or_reuse_key <alias> [--models=M] [--budget=N] [--no-budget] [--duration=D] [--dry-run]
#       Mints a new virtual key for the alias and deletes the previous key
#       with that alias (rotate-and-replace). Callers probe their own config
#       first for reuse. Prints the key (sk-...) to stdout.
#       Returns 1 on failure. Requires LITELLM_MASTER_KEY to be set.
#
#   update_env_var <project_dir> <VAR> <value>
#       Replaces or appends VAR="<value>" in <project_dir>/.env, preserving
#       every other line. No-op when .env is missing. Enforces 600. Used by
#       03a-03d to record minted virtual keys (the credential record).

# Ensure logging helpers are available
if ! declare -F log_error >/dev/null 2>&1; then
  source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
fi

# Resolve LITELLM_MASTER_KEY from environment, .env, or interactive prompt.
resolve_master_key() {
  local project_dir="$1"

  # 1. Already set in environment
  if [ -n "${LITELLM_MASTER_KEY:-}" ]; then
    return 0
  fi

  # 2. Read from .env
  if [ -f "$project_dir/.env" ]; then
    local found_key
    found_key="$(sed -n 's/^LITELLM_MASTER_KEY="*\([^"]*\).*/\1/p' "$project_dir/.env" 2>/dev/null || true)"
    if [ -n "$found_key" ]; then
      LITELLM_MASTER_KEY="$found_key"
      export LITELLM_MASTER_KEY
      return 0
    fi
  fi

  # 3. Prompt if interactive, else fail
  if [ "${AUTO_YES:-false}" = true ]; then
    log_error "LITELLM_MASTER_KEY not found. Set it in .env or environment."
    return 1
  elif is_interactive; then
    log_warn "LITELLM_MASTER_KEY not found in env or .env."
    log_info "Enter LITELLM_MASTER_KEY (or Ctrl+C to abort):" >&2
    read -r LITELLM_MASTER_KEY < /dev/tty
    if [ -z "$LITELLM_MASTER_KEY" ]; then
      log_error "LITELLM_MASTER_KEY is required to mint virtual keys."
      return 1
    fi
    export LITELLM_MASTER_KEY
    return 0
  fi

  log_error "LITELLM_MASTER_KEY not found. Set it in .env or environment."
  return 1
}

# Update or append VAR="<value>" in <project_dir>/.env, preserving every
# other line (comments, user vars, ordering). No-op when .env is missing.
# Enforces 600 on every write. Used by 03a-03d to record minted virtual
# keys — the .env credential record. The value passes through ENVIRON
# (not awk -v) so escape sequences in it are never mangled.
# Usage: update_env_var <project_dir> <VAR> <value>
update_env_var() {
  local project_dir="$1" var="$2" value="$3"
  local env_file="$project_dir/.env"
  # Missing .env = the record was NOT made — fail loudly (the callers warn;
  # a false "recorded" claim would send users to a file without the key).
  if [ ! -f "$env_file" ]; then
    return 1
  fi
  local tmp
  # Same-dir temp: the mv below is then a rename (atomic) — a cross-device
  # mktemp default (/tmp) would make it copy+unlink, interruptible mid-write.
  tmp=$(mktemp "$project_dir/.env.XXXXXX") || return 1
  if ! V="$var" L="${var}=\"${value}\"" awk '
      BEGIN { v = ENVIRON["V"]; l = ENVIRON["L"] }
      index($0, v "=") == 1 { print l; found = 1; next }
      { print }
      END { if (!found) { print ""; print l } }
    ' "$env_file" > "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  chmod 600 "$tmp"
  mv "$tmp" "$env_file"
  return 0
}

# Validate a MaaS key against the /models endpoint.
# Returns: 0=valid, 1=invalid (401/403), 2=unreachable.
validate_maas_key() {
  local key="$1" base="$2"
  local http_code
  http_code=$(curl -s -o /dev/null -w "%{http_code}" -m 10 \
    "$base/models" --config - 2>/dev/null <<CURLCFG || echo "000"
header = "Authorization: Bearer $key"
CURLCFG
)
  case "$http_code" in
    200) return 0 ;;
    401|403) return 1 ;;
    *) return 2 ;;
  esac
}

# Report a failed virtual-key probe with the cause disambiguated: when the
# gateway is unreachable the recorded key may be perfectly fine — saying
# "invalid or expired" sends the user key-hunting for the wrong reason.
# Usage: warn_vk_probe_failure "<message when the key was actually rejected>"
warn_vk_probe_failure() {
  if curl -sf -m 5 http://127.0.0.1:4000/health/liveliness >/dev/null 2>&1; then
    log_warn "$1"
  else
    log_warn "Gateway unreachable — cannot validate the recorded key (it may be fine); minting will need the gateway up."
  fi
}

# Mint a scoped virtual key from LiteLLM (rotates: deletes any previous key
# with the same alias). Prints the key to stdout. Log messages go to stderr.
mint_or_reuse_key() {
  local alias="$1"; shift
  local models="" budget="100" duration="" no_budget=false dry_run=false
  for arg in "$@"; do
    case "$arg" in
      --models=*)     models="${arg#--models=}" ;;
      --budget=*)     budget="${arg#--budget=}" ;;
      --duration=*)   duration="${arg#--duration=}" ;;
      --no-budget)    no_budget=true ;;
      --dry-run)      dry_run=true ;;
    esac
  done

  if [ -z "${LITELLM_MASTER_KEY:-}" ]; then
    log_error "LITELLM_MASTER_KEY not set. Call resolve_master_key first."
    return 1
  fi

  local litellm_url="http://127.0.0.1:4000"

  # ── Dry run ──
  if [ "$dry_run" = true ]; then
    echo "sk-dryrun-placeholder"
    return 0
  fi

  # ── Build request body ──
  local jq_args=(--arg alias "$alias")
  local jq_filter='{key_alias: $alias'
  if [ -n "$models" ]; then
    local models_json
    models_json=$(echo "$models" | tr ',' '\n' | jq -R . | jq -s .)
    jq_args+=(--argjson models "$models_json")
    jq_filter+=', models: $models'
  fi
  if [ "$no_budget" = false ] && [ -n "$budget" ]; then
    jq_args+=(--argjson budget "$budget")
    jq_filter+=', max_budget: $budget'
  fi
  if [ -n "$duration" ]; then
    jq_args+=(--arg duration "$duration")
    jq_filter+=', duration: $duration'
  fi
  jq_filter+='}'
  local body
  body=$(jq -n "${jq_args[@]}" "$jq_filter")

  # ── Look up existing key with same alias (deleted after mint) ──
  local existing_key_id=""
  local key_list
  key_list=$(curl -sf -m 10 "$litellm_url/key/list" \
    --config - 2>/dev/null <<CURLCFG || true
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
)
  if [ -n "$key_list" ]; then
    local key_lookup_count=0
    local key_id key_info found_alias
    for key_id in $(echo "$key_list" | jq -r '.keys[]' 2>/dev/null); do
      if [ "$key_lookup_count" -ge 50 ]; then
        log_warn "Key lookup capped at 50 keys. If alias '$alias' exists beyond #50, a new key will be minted."
        break
      fi
      key_lookup_count=$((key_lookup_count + 1))
      key_info=$(curl -sf -m 10 --config - 2>/dev/null <<CURLCFG || true
url = "$litellm_url/key/info?key=$key_id"
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
)
      if [ -n "$key_info" ]; then
        found_alias=$(echo "$key_info" | jq -r '.info.key_alias // empty' 2>/dev/null)
        if [ "$found_alias" = "$alias" ]; then
          existing_key_id="$key_id"
          break
        fi
      fi
    done
  fi

  # ── Mint the key (retry with backoff) ──
  # Mint BEFORE deleting the old key so the user always has a working key.
  # LiteLLM enforces unique key aliases: when the alias is already taken the
  # mint returns 400 "already exists" — on that collision, delete the
  # existing key (its alias slot is being replaced) and retry immediately.
  local max_attempts=3 response="" attempt
  for attempt in $(seq 1 $max_attempts); do
    # `|| true`: a connection-level failure (gateway down) must reach the
    # retry/backoff below, not kill the caller via set -e — the retry loop
    # was dead for exactly the transient failures it exists for.
    response=$(curl -s --connect-timeout 10 --max-time 30 -X POST "$litellm_url/key/generate" \
      --config - \
      -H "Content-Type: application/json" \
      -d "$body" 2>/dev/null <<CURLCFG
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
) || true
    if echo "$response" | jq -e '.key' &>/dev/null; then
      break
    fi
    if [ -n "$existing_key_id" ] && printf '%s' "$response" | grep -q "already exists"; then
      log_info "Alias '$alias' already exists — replacing its key." >&2
      local delete_body
      delete_body=$(jq -nc --arg id "$existing_key_id" '{keys: [$id]}')
      local collision_delete_rc=0
      curl -s -m 10 -X POST "$litellm_url/key/delete" \
        --config - \
        -H "Content-Type: application/json" \
        -d "$delete_body" &>/dev/null <<CURLCFG && collision_delete_rc=0 || collision_delete_rc=$?
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
      if [ "$collision_delete_rc" -ne 0 ]; then
        log_warn "Failed to delete the existing '$alias' key (rc=$collision_delete_rc) — retrying the mint." >&2
      else
        existing_key_id=""
      fi
      continue
    fi
    if [ "$attempt" -lt $max_attempts ]; then
      local delay=$((attempt * 5))
      log_info "Attempt $attempt failed. Retrying in ${delay}s..." >&2
      sleep "$delay"
    else
      log_error "Failed to mint virtual key after $max_attempts attempts."
      log_dim "Check that LiteLLM is healthy and LITELLM_MASTER_KEY is correct." >&2
      log_dim "Last response: $(printf '%s' "$response" | head -c 200)" >&2
      return 1
    fi
  done

  # ── Delete old key only after successful mint ──
  if [ -n "$existing_key_id" ]; then
    log_info "Deleting existing key with alias '$alias'." >&2
    local delete_body
    delete_body=$(jq -nc --arg id "$existing_key_id" '{keys: [$id]}')
    local delete_rc
    curl -sf -m 10 -X POST "$litellm_url/key/delete" \
      --config - \
      -H "Content-Type: application/json" \
      -d "$delete_body" &>/dev/null <<CURLCFG && delete_rc=0 || delete_rc=$?
header = "Authorization: Bearer $LITELLM_MASTER_KEY"
CURLCFG
    if [ "$delete_rc" -ne 0 ]; then
      log_warn "Failed to delete existing key with alias '$alias'. Old key may still be active." >&2
    fi
  fi

  local key
  key=$(echo "$response" | jq -r '.key')
  if [ -z "$key" ] || [ "$key" = "null" ]; then
    log_error "Failed to mint virtual key."
    log_dim "Response: $(printf '%s' "$response" | jq -r 'if .key then "unexpected shape (key present)" else . end' | head -c 200)" >&2
    return 1
  fi

  echo "$key"
}
