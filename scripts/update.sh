#!/usr/bin/env bash
set -euo pipefail

# ════════════════════════════════════════════════════════════════════════════
# scripts/update.sh — Check and update installed components
# ════════════════════════════════════════════════════════════════════════════
#
# Usage:
#   ./scripts/update.sh              # interactive: show table, ask which to update
#   ./scripts/update.sh --all        # update all components with updates available
#   ./scripts/update.sh --check      # just check versions, don't update
#   ./scripts/update.sh --dry-run    # show what would be updated (no changes)
#   ./scripts/update.sh --no-commit  # apply updates, leave pin changes uncommitted
#
# Detects installed components, checks current vs latest versions, and
# offers selective updates. Does NOT touch passwords, API keys, or
# virtual keys. Updates binaries, npm packages, and Docker images; the
# slim and docker methods also bump pinned versions in tracked files
# (helpers/versions.sh, config templates, docker-compose.yml, and — for
# slim — the INSTALLATION.md/REFERENCE.md version references), commit those
# changes (unless --no-commit), and regenerate the affected tool configs.
#
# Standalone: yes — ./scripts/update.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/helpers/common.sh"
source "$SCRIPT_DIR/helpers/versions.sh"  # the versions manifest (SLIM_VERSION, OPENCODE_MIN_VERSION, bundle pins)


# Project version (display only)
PROJECT_VERSION=$(sed -n '1p' "$PROJECT_DIR/VERSION" 2>/dev/null | tr -d '[:space:]' || true)
PROJECT_VERSION=${PROJECT_VERSION:-unknown}

# ── Flags ──
CHECK_ONLY=false
UPDATE_ALL=false
DRY_RUN=false
NO_COMMIT=false
SELFTEST=false
OPENCODE_UPDATE_SELECTED=false

for arg in "$@"; do
  case "$arg" in
    --check)      CHECK_ONLY=true ;;
    --all)        UPDATE_ALL=true ;;
    --dry-run)    DRY_RUN=true ;;
    --no-commit)  NO_COMMIT=true ;;
    --selftest)   SELFTEST=true ;;
    --help|-h)
      echo "Usage: ./scripts/update.sh [--check|--all|--dry-run|--no-commit|--selftest]"
      echo ""
      echo "  (no flags)    Interactive: show versions, ask which to update"
      echo "  --check       Show version table only, don't update"
      echo "  --all         Update all components with updates available"
      echo "  --dry-run     Show what would be updated, make no changes"
      echo "  --no-commit   Apply updates but leave the pin-file changes uncommitted"
      echo "                (review with git status, commit manually)"
      echo "  --selftest    Run the decision-logic fixtures (no network, no updates)"
      exit 0
      ;;
    *) log_error "Unknown flag: $arg"; exit 1 ;;
  esac
done

# ── Component arrays ──
# Each component: name | current_ver | latest_ver | update_method | category
# update_method: npm:<pkg> | curl:<url> | docker:<service>:<image>:<tag_prefix> | slim
# category: "tool" (coding tools) | "infra" (LiteLLM + observability)
COMPONENTS=()
CUR_VERSIONS=()
NEW_VERSIONS=()
UPDATE_METHODS=()
UPDATE_AVAILABLE=()
CATEGORIES=()

# ── Version check helpers ──

# Get latest version from GitHub releases API
github_latest() {
  local repo="$1"
  curl -sLf -m 10 "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('tag_name',''))" 2>/dev/null
}

# Get latest version from npm
npm_latest() {
  local pkg="$1"
  if command -v npm >/dev/null 2>&1; then
    timeout 15 npm view "$pkg" version 2>/dev/null || true
  else
    # Fallback: query the registry directly (scoped packages use /<scope>/<name>/latest)
    local enc="${pkg//@/%40}"
    curl -sLf -m 10 "https://registry.npmjs.org/${enc}/latest" 2>/dev/null \
      | python3 -c "import json,sys; print(json.load(sys.stdin).get('version',''))" 2>/dev/null || true
  fi
}

# Strip leading 'v' from version strings
strip_v() {
  echo "$1" | sed 's/^v//'
}

# Compare versions: returns 0 if different (update available), 1 if same
version_differs() {
  local cur="$1" new="$2"
  [ -n "$cur" ] && [ -n "$new" ] && [ "$cur" != "$new" ]
}

# Commit the given tracked files, or remind about --no-commit when the
# flag is set (the pin mutations still happen — only the commit is
# suppressed). Usage: _maybe_commit <message> <file>...
_maybe_commit() {
  local _msg="$1"; shift
  if [ "$NO_COMMIT" = true ]; then
    log_warn "--no-commit: pin changes left uncommitted — review with git status and commit manually"
    return 0
  fi
  git -C "$PROJECT_DIR" commit --only "$@" -m "$_msg" --quiet 2>/dev/null \
    || log_warn "Commit failed: $_msg"
}

# The slim floor guard: true (0) when a slim update may proceed — the
# installed opencode meets the floor, OR the opencode update is selected
# in this run (opencode is ordered first, so the binary lifts first).
# Usage: _slim_floor_ok <installed_oc_ver> <min_oc_ver> <opencode_selected>
_slim_floor_ok() {
  local _ver="$1" _min="$2" _selected="$3"
  if [ "$_selected" != true ] && ! version_ge "${_ver:-0}" "$_min"; then
    return 1
  fi
  return 0
}

# Reorder the SELECTED indices so opencode comes first (slim's installer
# requires the upgraded binary; the selection order must not matter).
# Operates on the SELECTED/COMPONENTS globals (pure extraction of the
# main-flow block — testable via --selftest).
_reorder_opencode_first() {
  local _reordered=() idx
  for idx in "${SELECTED[@]}"; do
    if [ "${COMPONENTS[$idx]}" = "opencode" ]; then _reordered+=("$idx"); fi
  done
  for idx in "${SELECTED[@]}"; do
    if [ "${COMPONENTS[$idx]}" != "opencode" ]; then _reordered+=("$idx"); fi
  done
  SELECTED=("${_reordered[@]}")
}

# ── Check each component ──
check_components() {
  local name cur new method

  # ── Coding Tools ──

  # 1. opencode (v2 channel — npm registry @opencode/cli is the version source;
  # the GitHub sst/opencode release feed tracks the v1 line and must not be used)
  name="opencode"
  cur=$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || echo "")
  new=$(strip_v "$(npm_latest @opencode/cli)")
  method="curl:https://opencode.ai/v2/install"
  _store_component "$name" "$cur" "$new" "$method" "tool"

  # 2. oh-my-opencode-slim
  name="oh-my-opencode-slim"
  cur=$(slim_version "$PROJECT_DIR")
  new=$(npm_latest oh-my-opencode-slim)
  method="slim"
  _store_component "$name" "$cur" "$new" "$method" "tool"

  # 3. Codex CLI
  name="codex"
  cur=$(codex --version 2>/dev/null | sed 's/codex-cli //' || echo "")
  new=$(npm_latest @openai/codex)
  method="npm:@openai/codex"
  _store_component "$name" "$cur" "$new" "$method" "tool"

  # 4. Claude Code
  name="claude-code"
  cur=$(claude --version 2>/dev/null | sed 's/ (Claude Code)//' || echo "")
  new=$(npm_latest @anthropic-ai/claude-code)
  method="npm:@anthropic-ai/claude-code"
  _store_component "$name" "$cur" "$new" "$method" "tool"

  # 5. Pi agent
  name="pi"
  cur=$(pi --version 2>/dev/null || echo "")
  new=$(npm_latest @earendil-works/pi-coding-agent)
  # pi.dev-managed install (~/.pi/agent/bin/pi) shadows the npm global —
  # npm install -g cannot update it. Route to pi's own self-updater.
  _pi_real=$(readlink -f "$(command -v pi 2>/dev/null)" 2>/dev/null || true)
  if [ -n "$_pi_real" ] && [[ "$_pi_real" == "$HOME/.pi/"* ]]; then
    method="pi-self"
  else
    method="npm:@earendil-works/pi-coding-agent"
  fi
  _store_component "$name" "$cur" "$new" "$method" "tool"

  # 5b. rea-agents (bundle pin — drift display only, never auto-updated;
  # pins move via repo releases, restore via 04_skills_mcps.sh --refresh-only)
  name="rea-agents"
  cur=$(rea --version 2>/dev/null | sed 's/^v//' | tr -d '[:space:]' || echo "")
  new="$REA_AGENTS_VERSION"
  method="bundle-pin"
  _store_component "$name" "$cur" "$new" "$method" "tool"

  # 5c. @drawio/mcp (bundle pin — drift display only, never auto-updated)
  name="@drawio/mcp"
  cur=$(npm ls -g --depth=0 @drawio/mcp 2>/dev/null | sed -n 's/.*@drawio\/mcp@\([0-9.]*\).*/\1/p' | head -1 || true)
  if [ -z "$cur" ]; then
    # npm ls -g only sees the invoking shell's npm prefix — fall back to
    # the registered entry path (agent configs; opencode.json is JSONC-tolerant
    # via strip_jsonc — the slim installer can rewrite it with comments; the
    # codex TOML registration is not probed here) and the common system
    # prefixes, reading the version from the installed package.json.
    _entry=$(strip_jsonc "$HOME/.config/opencode/opencode.json" 2>/dev/null | jq -r '.mcp.servers.drawio.command[1] // empty' 2>/dev/null || true)
    if [ -z "$_entry" ]; then
      _entry=$(jq -r '.mcpServers.drawio.args[0] // empty' "$HOME/.claude.json" 2>/dev/null || true)
    fi
    if [ -z "$_entry" ]; then
      _entry=$(jq -r '.mcpServers.drawio.args[0] // empty' "$HOME/.pi/agent/mcp.json" 2>/dev/null || true)
    fi
    # NOTE: the trailing space below is load-bearing — the unquoted
    # ${_pkgdirs} expansion turns the derived dir into its own loop
    # candidate. Only absolute entry paths yield a usable candidate.
    _pkgdirs=""
    if [[ "$_entry" == /* ]]; then
      _pkgdirs="$(dirname "$(dirname "$_entry")") "
    fi
    for _pkgdir in ${_pkgdirs}/usr/local/lib/node_modules/@drawio/mcp /usr/lib/node_modules/@drawio/mcp; do
      if [ -f "$_pkgdir/package.json" ]; then
        cur=$(jq -r '.version // empty' "$_pkgdir/package.json" 2>/dev/null || true)
        if [ -n "$cur" ]; then
          break
        fi
      fi
    done
  fi
  new="$DRAWIO_MCP_VERSION"
  method="bundle-pin"
  _store_component "$name" "$cur" "$new" "$method" "tool"

  # ── Infrastructure (LiteLLM + Observability) ──

  # 6. LiteLLM (Docker)
  name="litellm"
  cur=$(strip_v "$(compose_image_tag litellm "$PROJECT_DIR/docker-compose.yml")")
  new=$(strip_v "$(github_latest BerriAI/litellm)")
  method="docker:litellm:ghcr.io/berriai/litellm:v"
  _store_component "$name" "$cur" "$new" "$method" "infra"

  # 7. Prometheus (Docker)
  name="prometheus"
  cur=$(strip_v "$(compose_image_tag prometheus "$PROJECT_DIR/docker-compose.yml")")
  new=$(strip_v "$(github_latest prometheus/prometheus)")
  method="docker:prometheus:prom/prometheus:v"
  _store_component "$name" "$cur" "$new" "$method" "infra"

  # 8. Grafana (Docker)
  name="grafana"
  cur=$(strip_v "$(compose_image_tag grafana "$PROJECT_DIR/docker-compose.yml")")
  new=$(strip_v "$(github_latest grafana/grafana)")
  method="docker:grafana:grafana/grafana:"
  _store_component "$name" "$cur" "$new" "$method" "infra"

  # 9. PostgreSQL (display-only — pinned, never auto-updated)
  name="postgres"
  cur=$(strip_v "$(compose_image_tag postgres "$PROJECT_DIR/docker-compose.yml")")
  new=""
  method="pinned"
  _store_component "$name" "$cur" "$new" "$method" "infra"
}

# Store component info in arrays
_store_component() {
  local name="$1" cur="$2" new="$3" method="$4" cat="$5"
  COMPONENTS+=("$name")
  CUR_VERSIONS+=("$cur")
  NEW_VERSIONS+=("$new")
  UPDATE_METHODS+=("$method")
  CATEGORIES+=("$cat")
  if version_differs "$cur" "$new"; then
    UPDATE_AVAILABLE+=("yes")
  else
    UPDATE_AVAILABLE+=("no")
  fi
  # Bundle pins are display/drift rows: never selectable for update and
  # never counted as "updates available" (pins move via repo releases).
  # (Plain `if`, not `[ ] &&` — a failing test as the function's last
  # command would return 1 and trip set -e at the call site.)
  if [ "$method" = "bundle-pin" ]; then
    UPDATE_AVAILABLE[${#UPDATE_AVAILABLE[@]}-1]="no"
  fi
}

# ── Print a single component row ──
_print_row() {
  local i="$1"
  local name="${COMPONENTS[$i]}"
  local cur="${CUR_VERSIONS[$i]}"
  local new="${NEW_VERSIONS[$i]}"
  local avail="${UPDATE_AVAILABLE[$i]}"

  [ -z "$cur" ] && cur="${C_DIM}(not installed)${C_RESET}"
  [ -z "$new" ] && new="${C_DIM}(unknown)${C_RESET}"

  local status
  if [ "${UPDATE_METHODS[$i]}" = "pinned" ]; then
    new="—"
    status="${C_DIM}pinned — major upgrades are manual (data dir format changes; dump first: docker compose exec -T db pg_dump --clean --if-exists -U llmproxy litellm > dump.sql)${C_RESET}"
  elif [ "${UPDATE_METHODS[$i]}" = "bundle-pin" ]; then
    # Drift row: installed version vs the repo pin (helpers/versions.sh).
    if [ -z "${CUR_VERSIONS[$i]}" ]; then
      status="${C_DIM}not installed${C_RESET}"
    elif [ "$cur" = "$new" ]; then
      status="${C_GREEN}up to date (pinned)${C_RESET}"
    else
      status="${C_YELLOW}pin drift — restore via scripts/04_skills_mcps.sh --refresh-only${C_RESET}"
    fi
  elif [ "$avail" = "yes" ]; then
    status="${C_YELLOW}update available${C_RESET}"
  elif [ -z "${CUR_VERSIONS[$i]}" ]; then
    status="${C_DIM}—${C_RESET}"
  elif [ -z "${NEW_VERSIONS[$i]}" ]; then
    status="${C_DIM}unknown${C_RESET}"
  else
    status="${C_GREEN}up to date${C_RESET}"
  fi

  printf "  %-22s %-12s %-12s %b\n" "$name" "$cur" "$new" "$status"
}

# ── Display version table (grouped) ──
show_table() {
  local count=${#COMPONENTS[@]}
  local updates_found=0

  for ((i = 0; i < count; i++)); do
    [ "${UPDATE_AVAILABLE[$i]}" = "yes" ] && updates_found=$((updates_found + 1))
  done

  echo ""
  echo -e "  ${C_DIM}Project version: v${PROJECT_VERSION}${C_RESET}"
  echo -e "  ${C_BOLD}Coding Tools${C_RESET}"
  printf "  ${C_DIM}%-22s %-12s %-12s %s${C_RESET}\n" "Component" "Current" "Latest" "Status"
  printf "  ${C_DIM}%-22s %-12s %-12s %s${C_RESET}\n" "──────────" "───────" "──────" "──────"
  for ((i = 0; i < count; i++)); do
    [ "${CATEGORIES[$i]}" = "tool" ] && _print_row "$i"
  done

  echo ""
  echo -e "  ${C_BOLD}Infrastructure (LiteLLM + Observability)${C_RESET}"
  printf "  ${C_DIM}%-22s %-12s %-12s %s${C_RESET}\n" "Component" "Current" "Latest" "Status"
  printf "  ${C_DIM}%-22s %-12s %-12s %s${C_RESET}\n" "──────────" "───────" "──────" "──────"
  for ((i = 0; i < count; i++)); do
    [ "${CATEGORIES[$i]}" = "infra" ] && _print_row "$i"
  done

  echo ""
  if [ $updates_found -gt 0 ]; then
    log_info "$updates_found component(s) with updates available"
  else
    log_ok "No components with updates available (pinned rows can still show drift)"
  fi

  UPDATES_FOUND=$updates_found
}

# ── Interactive component selection (grouped) ──
select_components() {
  local count=${#COMPONENTS[@]}
  local updatable=()
  local idx=1

  # Build list of updatable components
  for ((i = 0; i < count; i++)); do
    if [ "${UPDATE_AVAILABLE[$i]}" = "yes" ]; then
      updatable+=("$i")
    fi
  done

  if [ ${#updatable[@]} -eq 0 ]; then
    return 0
  fi

  echo ""
  echo -e "  ${C_BOLD}Select components to update:${C_RESET}"

  # Coding Tools section
  local has_tools=false
  for u_idx in "${updatable[@]}"; do
    if [ "${CATEGORIES[$u_idx]}" = "tool" ]; then
      has_tools=true
      break
    fi
  done
  if [ "$has_tools" = true ]; then
    echo ""
    echo -e "  ${C_DIM}Coding Tools:${C_RESET}"
    for u_idx in "${updatable[@]}"; do
      if [ "${CATEGORIES[$u_idx]}" = "tool" ]; then
        local name="${COMPONENTS[$u_idx]}"
        local cur="${CUR_VERSIONS[$u_idx]}"
        local new="${NEW_VERSIONS[$u_idx]}"
        printf "    ${C_BOLD}%d)${C_RESET} %-20s ${C_DIM}%s → %s${C_RESET}\n" "$idx" "$name" "$cur" "$new"
        idx=$((idx + 1))
      fi
    done
  fi

  # Infrastructure section
  local has_infra=false
  for u_idx in "${updatable[@]}"; do
    if [ "${CATEGORIES[$u_idx]}" = "infra" ]; then
      has_infra=true
      break
    fi
  done
  if [ "$has_infra" = true ]; then
    echo ""
    echo -e "  ${C_DIM}Infrastructure:${C_RESET}"
    for u_idx in "${updatable[@]}"; do
      if [ "${CATEGORIES[$u_idx]}" = "infra" ]; then
        local name="${COMPONENTS[$u_idx]}"
        local cur="${CUR_VERSIONS[$u_idx]}"
        local new="${NEW_VERSIONS[$u_idx]}"
        printf "    ${C_BOLD}%d)${C_RESET} %-20s ${C_DIM}%s → %s${C_RESET}\n" "$idx" "$name" "$cur" "$new"
        idx=$((idx + 1))
      fi
    done
  fi

  echo ""
  echo -e "  ${C_DIM}Enter numbers (e.g. 1,3,5), 'all', or Enter to skip:${C_RESET}"
  echo -ne "  ${C_BOLD}Choice${C_RESET}: "
  local choice
  read -r choice < /dev/tty || choice=""

  SELECTED=()
  if [ -z "$choice" ] || [ "$choice" = "skip" ]; then
    return 0
  fi

  if [ "$choice" = "all" ]; then
    SELECTED=("${updatable[@]}")
    return 0
  fi

  # Parse comma-separated numbers
  IFS=',' read -ra nums <<< "$choice"
  for num in "${nums[@]}"; do
    if [[ "$num" =~ ^[0-9]+$ ]] && [ "$num" -ge 1 ] && [ "$num" -le "${#updatable[@]}" ]; then
      local array_idx=$((num - 1))
      SELECTED+=("${updatable[$array_idx]}")
    fi
  done
}

# ── Update a single component ──
update_component() {
  local idx="$1"
  local name="${COMPONENTS[$idx]}"
  local method="${UPDATE_METHODS[$idx]}"
  local new_ver="${NEW_VERSIONS[$idx]}"
  local cur_ver="${CUR_VERSIONS[$idx]}"

  echo ""
  log_info "Updating $name: $cur_ver → $new_ver"

  if [ "$DRY_RUN" = true ]; then
    log_dim "Would update $name using: $method"
    return 0
  fi

  case "$method" in
    bundle-pin)
      # Defensive: bundle pins are display-only (UPDATE_AVAILABLE is forced
      # "no" in _store_component) and can never be selected — but if that
      # ever regresses, fail loudly instead of silently no-op'ing.
      log_warn "$name is a bundle pin — never auto-updated (pins move via repo releases)"
      return 0
      ;;
    pi-self)
      # Managed install — pi's self-updater is the only working method.
      run_filtered "pi" pi update --self || { log_error "pi update --self failed"; return 1; }
      hash -r 2>/dev/null || true
      local now_ver
      now_ver=$(pi --version 2>/dev/null || echo "")
      if [ -n "$now_ver" ] && [ "$now_ver" != "$cur_ver" ]; then
        log_ok "pi updated to $now_ver"
      else
        log_warn "pi still at ${cur_ver:-unknown} after pi update --self (latest known: $new_ver)"
      fi
      ;;
    npm:*)
      local pkg="${method#npm:}"
      local npm_prefix
      npm_prefix=$(npm config get prefix 2>/dev/null || echo "")
      if [ -n "$npm_prefix" ] && [ -w "$npm_prefix/lib/node_modules" ] 2>/dev/null; then
        run_filtered "npm" npm install -g "$pkg@latest" || { log_error "$name update failed"; return 1; }
      else
        log_info "npm global prefix not writable — using sudo"
        run_filtered "npm" sudo npm install -g "$pkg@latest" || { log_error "$name update failed"; return 1; }
      fi
      hash -r 2>/dev/null || true
      log_ok "$name npm package updated to $(npm_latest "$pkg")"
      ;;

    curl:*)
      local url="${method#curl:}"
      local tmpfile
      tmpfile=$(mktemp /tmp/update_XXXXXX.sh)
      if curl -fsSL --max-time 60 "$url" -o "$tmpfile"; then
        if ! run_filtered "$name" bash "$tmpfile"; then
          rm -f "$tmpfile"
          log_error "$name update failed"
          return 1
        fi
        hash -r 2>/dev/null || true
        # The installer drops binaries into ~/.opencode/bin; make sure the
        # re-apply below (and this shell) resolve the new binary (mirrors 03a).
        [ "$name" = "opencode" ] && [ -d "$HOME/.opencode/bin" ] && export PATH="$HOME/.opencode/bin:$PATH"
        log_ok "$name updated"
        # Binary upgrades change the on-disk layout/version; re-run 03a so the
        # config migration (v2 mcp.servers shape, permissions, template regen)
        # lands in the same pass. Mirrors the slim method's re-apply below.
        if [ "$name" = "opencode" ]; then
          log_info "Re-applying opencode configs via 03a_opencode.sh..."
          "$SCRIPT_DIR/03a_opencode.sh" || log_warn "Config re-apply failed — run ./scripts/03a_opencode.sh manually"
        fi
      else
        rm -f "$tmpfile"
        log_error "Failed to download $name update"
        return 1
      fi
      rm -f "$tmpfile"
      ;;

    slim)
      # Fail early if the latest version is unknown — don't update the
      # plugin before the repo pins can be bumped to match.
      if [ -z "$new_ver" ]; then
        log_error "Cannot update oh-my-opencode-slim: latest version unknown"
        return 1
      fi
      # Floor guard: slim ${new_ver} requires OpenCode >= ${OPENCODE_MIN_VERSION}.
      # Refuse when the installed opencode is below the floor UNLESS the opencode
      # update is also selected in this run — in that case opencode is ordered
      # BEFORE slim (see _reorder_opencode_first) so the binary upgrade lifts
      # the version first.
      local _oc_min="${OPENCODE_MIN_VERSION:-2.3.0}"
      local _oc_ver
      _oc_ver=$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
      if ! _slim_floor_ok "${_oc_ver:-0}" "$_oc_min" "$OPENCODE_UPDATE_SELECTED"; then
        log_error "Cannot update oh-my-opencode-slim: update opencode first — slim ${new_ver} requires OpenCode >= ${_oc_min} (installed: ${_oc_ver:-none})"
        return 1
      fi
      # Update slim plugin
      run_filtered "slim" bunx "oh-my-opencode-slim@latest" install --no-tui \
        || { log_error "oh-my-opencode-slim update failed"; return 1; }
      # Update SLIM_VERSION in the versions manifest (repo file mutation)
      log_warn "Updating SLIM_VERSION in tracked file scripts/helpers/versions.sh"
      backup_with_prune "$SCRIPT_DIR/helpers/versions.sh" >/dev/null
      sed -i "s/SLIM_VERSION=\"[^\"]*\"/SLIM_VERSION=\"$new_ver\"/" "$SCRIPT_DIR/helpers/versions.sh"
      # Also update $schema pin in slim template to prevent repo drift
      sed -i "s|oh-my-opencode-slim@[0-9.]*|oh-my-opencode-slim@${new_ver}|" \
        "$PROJECT_DIR/configs/opencode/oh-my-opencode-slim.json.template"
      # (No opencode.json.template pin anymore — slim's installer owns the
      # live plugins entry; the template carries no plugin spec.)
      # Keep doc version references in sync (INSTALLATION.md 03a section,
      # REFERENCE.md plugin section) so pins and docs don't drift
      sed -i 's|oh-my-opencode-slim plugin (v\?[0-9]\+\.[0-9]\+\.[0-9]\+|oh-my-opencode-slim plugin (v'"${new_ver}"'|' \
        "$PROJECT_DIR/INSTALLATION.md"
      sed -i 's|`oh-my-opencode-slim` (v\?[0-9]\+\.[0-9]\+\.[0-9]\+|`oh-my-opencode-slim` (v'"${new_ver}"'|' \
        "$PROJECT_DIR/REFERENCE.md"
      _maybe_commit "Bump SLIM_VERSION to $new_ver" scripts/helpers/versions.sh configs/opencode/oh-my-opencode-slim.json.template INSTALLATION.md REFERENCE.md
      # Re-apply opencode configs from repo templates. The slim installer
      # preserves the existing config (stale $schema version) and rewrites
      # opencode.json with looser permissions; 03a_opencode.sh regenerates
      # both from templates and enforces chmod 600 (idempotent).
      log_info "Re-applying opencode configs from templates..."
      "$SCRIPT_DIR/03a_opencode.sh" || log_warn "Config re-apply failed — run ./scripts/03a_opencode.sh manually"
      log_ok "oh-my-opencode-slim updated to $new_ver"
      ;;

    docker:*)
      # Parse: docker:<service>:<image_prefix>:<tag_prefix>
      local rest="${method#docker:}"
      local service="${rest%%:*}"
      rest="${rest#*:}"
      local image_prefix="${rest%%:*}"
      local tag_prefix="${rest#*:}"

      # Update image tag in docker-compose.yml (repo file mutation)
      log_warn "Updating image tag in tracked file docker-compose.yml"
      backup_with_prune "$PROJECT_DIR/docker-compose.yml" >/dev/null
      sed -i "s|image: ${image_prefix}:${tag_prefix}.*|image: ${image_prefix}:${tag_prefix}${new_ver}|" "$PROJECT_DIR/docker-compose.yml"
      _maybe_commit "Bump ${image_prefix} to ${tag_prefix}${new_ver}" docker-compose.yml

      # Pull and restart
      run_filtered "docker" docker compose -f "$PROJECT_DIR/docker-compose.yml" pull "$service" || { log_error "$name pull failed"; return 1; }
      run_filtered "docker" docker compose -f "$PROJECT_DIR/docker-compose.yml" up -d "$service" || { log_error "$name restart failed"; return 1; }
      log_ok "$name updated to $new_ver"
      ;;
  esac
}

# ── Selftest: fixture tests for the update decision logic (no network) ──
# The real update methods (npm/curl/docker/slim) are exercised only by
# reviewed version bumps; this harness keeps the *decision* logic proven:
# version_differs, the bundle-pin never-updatable rule, the
# opencode-before-slim reorder, the slim floor guard, and the
# --no-commit gating (against a scratch git repo).
run_selftest() {
  local _fail=0
  _st_assert() {  # desc expected_rc cmd...
    local _desc="$1" _exp="$2"; shift 2
    local _rc
    "$@" >/dev/null 2>&1 && _rc=0 || _rc=$?
    if [ "$_rc" = "$_exp" ]; then
      log_ok "selftest: $_desc"
    else
      log_error "selftest: $_desc (rc=$_rc, expected $_exp)"
      _fail=$((_fail + 1))
    fi
  }

  # version_differs: 0 = differs (update available), 1 = same/empty
  _st_assert "version_differs: same → 1" 1 version_differs "1.0.0" "1.0.0"
  _st_assert "version_differs: different → 0" 0 version_differs "1.0.0" "1.0.1"
  _st_assert "version_differs: empty current → 1" 1 version_differs "" "1.0.0"
  _st_assert "version_differs: empty new → 1" 1 version_differs "1.0.0" ""

  # _store_component: bundle pins are never updatable, normal rows only on drift
  COMPONENTS=(); CUR_VERSIONS=(); NEW_VERSIONS=(); UPDATE_METHODS=(); CATEGORIES=(); UPDATE_AVAILABLE=()
  _store_component "test-pin" "1.0.0" "2.0.0" "bundle-pin" "tool"
  if [ "${UPDATE_AVAILABLE[0]}" = "no" ]; then log_ok "selftest: bundle-pin with drift stays not-updatable"; else log_error "selftest: bundle-pin with drift became updatable"; _fail=$((_fail + 1)); fi
  _store_component "test-tool" "1.0.0" "2.0.0" "npm:x" "tool"
  if [ "${UPDATE_AVAILABLE[1]}" = "yes" ]; then log_ok "selftest: normal row with drift is updatable"; else log_error "selftest: normal row with drift not updatable"; _fail=$((_fail + 1)); fi
  _store_component "test-tool2" "1.0.0" "1.0.0" "npm:y" "tool"
  if [ "${UPDATE_AVAILABLE[2]}" = "no" ]; then log_ok "selftest: normal row without drift is not updatable"; else log_error "selftest: normal row without drift updatable"; _fail=$((_fail + 1)); fi

  # _reorder_opencode_first: opencode first, the rest keep their order
  COMPONENTS=("opencode" "slim" "codex" "claude-code")
  SELECTED=(1 0 3)
  _reorder_opencode_first
  if [ "${SELECTED[0]}" = "0" ] && [ "${SELECTED[1]}" = "1" ] && [ "${SELECTED[2]}" = "3" ]; then
    log_ok "selftest: reorder puts opencode first, keeps the rest"
  else
    log_error "selftest: reorder got [${SELECTED[*]}], expected [0 1 3]"
    _fail=$((_fail + 1))
  fi
  SELECTED=(1 3)
  _reorder_opencode_first
  if [ "${SELECTED[0]}" = "1" ] && [ "${SELECTED[1]}" = "3" ]; then
    log_ok "selftest: reorder is a no-op without opencode"
  else
    log_error "selftest: reorder no-op case changed the order"
    _fail=$((_fail + 1))
  fi

  # _slim_floor_ok: the floor guard's four cases
  _st_assert "floor: below floor + not selected → refuse" 1 _slim_floor_ok "2.2.0" "2.3.0" false
  _st_assert "floor: below floor + selected → allow" 0 _slim_floor_ok "2.2.0" "2.3.0" true
  _st_assert "floor: at floor + not selected → allow" 0 _slim_floor_ok "2.3.0" "2.3.0" false
  _st_assert "floor: empty version + not selected → refuse" 1 _slim_floor_ok "" "2.3.0" false

  # _maybe_commit: the --no-commit gating against a scratch git repo
  local _scratch _saved_pd _saved_nc
  _scratch=$(mktemp -d)
  if git -C "$_scratch" init -q >/dev/null 2>&1 \
     && git -C "$_scratch" config user.email t@t >/dev/null 2>&1 \
     && git -C "$_scratch" config user.name t >/dev/null 2>&1 \
     && echo v1 > "$_scratch/pin.conf" \
     && git -C "$_scratch" add pin.conf >/dev/null 2>&1 \
     && git -C "$_scratch" commit -qm init >/dev/null 2>&1; then
    _saved_pd="$PROJECT_DIR"; _saved_nc="$NO_COMMIT"
    PROJECT_DIR="$_scratch"
    echo v2 > "$_scratch/pin.conf"
    NO_COMMIT=true
    _maybe_commit "test bump" pin.conf >/dev/null 2>&1
    if [ -z "$(git -C "$_scratch" log --oneline 2>/dev/null | grep 'test bump')" ]; then
      log_ok "selftest: --no-commit makes no commit"
    else
      log_error "selftest: --no-commit committed anyway"
      _fail=$((_fail + 1))
    fi
    NO_COMMIT=false
    _maybe_commit "test bump2" pin.conf >/dev/null 2>&1
    if [ -n "$(git -C "$_scratch" log --oneline 2>/dev/null | grep 'test bump2')" ]; then
      log_ok "selftest: without --no-commit the commit lands"
    else
      log_error "selftest: without --no-commit no commit was made"
      _fail=$((_fail + 1))
    fi
    PROJECT_DIR="$_saved_pd"
    NO_COMMIT="$_saved_nc"
  else
    log_error "selftest: could not set up the scratch git repo"
    _fail=$((_fail + 1))
  fi
  rm -rf "$_scratch"

  if [ "$_fail" -eq 0 ]; then
    log_done "selftest passed (15 fixtures)"
  else
    log_error "selftest failed ($_fail fixture(s))"
  fi
  return "$_fail"
}

# ── Main ──
log_step "Component Update Check"

# Selftest dispatch: fixtures only — no network, no version checks.
if [ "$SELFTEST" = true ]; then
  run_selftest && exit 0 || exit $?
fi

echo ""
echo -e "  ${C_DIM}Project version: v${PROJECT_VERSION}${C_RESET}"
echo -e "  ${C_DIM}Checks current vs latest versions for all installed components.${C_RESET}"
echo -e "  ${C_DIM}Updates binaries, npm packages, and Docker images; slim/docker methods${C_RESET}"
echo -e "  ${C_DIM}also bump pinned versions in tracked files, commit, and re-apply configs.${C_RESET}"
echo -e "  ${C_DIM}Passwords, API keys, and virtual keys are never touched.${C_RESET}"

# Verify we're in the project directory
if [ ! -f "$PROJECT_DIR/docker-compose.yml" ]; then
  log_error "docker-compose.yml not found. Run from the project directory."
  exit 1
fi

echo ""
log_info "Checking versions..."
check_components

# Show the version table
show_table
updates_found=${UPDATES_FOUND:-0}

if [ $updates_found -eq 0 ]; then
  exit 0
fi

if [ "$CHECK_ONLY" = true ]; then
  exit 0
fi

# Determine which components to update
SELECTED=()

if [ "$UPDATE_ALL" = true ]; then
  # Select all updatable components
  for ((i = 0; i < ${#COMPONENTS[@]}; i++)); do
    if [ "${UPDATE_AVAILABLE[$i]}" = "yes" ]; then
      SELECTED+=("$i")
    fi
  done
elif is_interactive; then
  select_components
else
  # Non-interactive without --all: skip
  log_dim "Non-interactive mode — use --all to update"
  exit 0
fi

if [ ${#SELECTED[@]} -eq 0 ]; then
  log_info "No components selected"
  exit 0
fi

# Enforce opencode-before-slim ordering when both are selected: slim's installer
# requires opencode >= $OPENCODE_MIN_VERSION, so the binary upgrade must run
# first regardless of the user's selection order. Also expose whether opencode
# is selected so the slim method's floor guard knows the upgrade is coming.
OPENCODE_UPDATE_SELECTED=false
for idx in "${SELECTED[@]}"; do
  if [ "${COMPONENTS[$idx]}" = "opencode" ]; then OPENCODE_UPDATE_SELECTED=true; fi
done
if [ "$OPENCODE_UPDATE_SELECTED" = true ]; then
  _reorder_opencode_first
fi

# Confirm
if is_interactive && [ "$DRY_RUN" = false ]; then
  echo ""
  echo -e "  ${C_BOLD}Will update:${C_RESET}"
  for idx in "${SELECTED[@]}"; do
    _name="${COMPONENTS[$idx]}"
    _cur="${CUR_VERSIONS[$idx]}"
    _new="${NEW_VERSIONS[$idx]}"
    echo -e "    ${C_DIM}$_name: $_cur → $_new${C_RESET}"
  done
  echo ""
  if ! prompt_yesno "Proceed with updates?" y; then
    log_info "Update cancelled"
    exit 0
  fi
fi

# Execute updates
echo ""
log_info "Updating ${#SELECTED[@]} component(s)..."

FAILED=0
for idx in "${SELECTED[@]}"; do
  update_component "$idx" || FAILED=$((FAILED + 1))
done

# Summary
echo ""
if [ $FAILED -gt 0 ]; then
  log_warn "Update complete with $FAILED failure(s)"
else
  log_ok "All updates complete"
fi

# Re-check versions
if [ "$DRY_RUN" = false ]; then
  echo ""
  log_info "Re-checking versions..."
  COMPONENTS=()
  CUR_VERSIONS=()
  NEW_VERSIONS=()
  UPDATE_METHODS=()
  UPDATE_AVAILABLE=()
  CATEGORIES=()
  check_components
  show_table
fi

# Refresh agent tool bundles to match any pins changed by the updates above.
# --refresh-only never adds a bundle to a tool that doesn't already have it.
if [ "$DRY_RUN" = false ]; then
  echo ""
  log_info "Refreshing agent skills & MCP bundles..."
  "$SCRIPT_DIR/04_skills_mcps.sh" --refresh-only || log_warn "Bundle refresh reported issues"
fi

# Offer to run validation
if [ "$DRY_RUN" = false ] && [ ${#SELECTED[@]} -gt 0 ]; then
  if [ $FAILED -gt 0 ]; then
    log_warn "Updates had failures — validation is especially important now"
  fi
  echo ""
  RUN_VALIDATION=true
  if [ "${AUTO_YES:-false}" != true ]; then
    if ! prompt_yesno "Run validation?" y; then
      RUN_VALIDATION=false
      log_info "Skipping validation"
    fi
  fi
  if [ "$RUN_VALIDATION" = true ]; then
    # Scope validation to the tools actually installed — a partial install would
    # otherwise fail checks for tools that were never installed.
    VALIDATE_ARGS=()
    command -v opencode &>/dev/null || VALIDATE_ARGS+=(--skip-opencode)
    command -v codex    &>/dev/null || VALIDATE_ARGS+=(--skip-codex)
    command -v claude   &>/dev/null || VALIDATE_ARGS+=(--skip-claude-code)
    command -v pi       &>/dev/null || VALIDATE_ARGS+=(--skip-pi)
    "$SCRIPT_DIR/05_validate.sh" ${VALIDATE_ARGS[@]+"${VALIDATE_ARGS[@]}"}
  fi
fi

# Surface update failures via exit code (0 on success, 1 when any failed).
# NOTE: `[ "$FAILED" -gt 0 ] && exit 1` cannot be used here — under
# `set -e` a failing test as the final command sets the script status to 1,
# so a clean run would wrongly exit non-zero.
if [ "$FAILED" -gt 0 ]; then exit 1; fi
