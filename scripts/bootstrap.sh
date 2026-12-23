#!/usr/bin/env bash
set -euo pipefail

# ─── bootstrap.sh — Install orchestrator (entry point) ────────────────────────
#
# Domain:        Orchestration
# Description:   Thin sequencer. Prompts for install location (default /home),
#                resolves the tool selection (interactive menu or --tool=),
#                ensures core prerequisites, runs the numbered pipeline steps
#                (01_env → 02_litellm → 03a/03b/03c/03d tools → 04_skills_mcps → 05_validate), and
#                prints a colored summary. This is the only script a human
#                needs to run. Each step is independently runnable too.
#
# Usage:
#   ./bootstrap.sh                          # interactive — prompts + tool menu
#   ./bootstrap.sh --tool=all               # install all (default)
#   ./bootstrap.sh --tool=litellm           # LiteLLM proxy only
#   ./bootstrap.sh --tool=opencode,codex    # custom combo
#   ./bootstrap.sh --virtual-key=sk-...     # reuse existing opencode virtual key
#   ./bootstrap.sh --dry-run                # preview without changes
#
# Non-interactive (CI / agent):
#   HUAWEI_MAAS_API_KEY=$KEY ./bootstrap.sh --tool=opencode
# ──────────────────────────────────────────────────────────────────────────────

REPO_URL="https://github.com/wallacelw/oh-my-coding-maas-gateway"
REPO_NAME="oh-my-coding-maas-gateway"

SCRIPT_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo ".")"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# ── Parse args (early — needed before standalone check) ──
VIRTUAL_KEY=""
DRY_RUN=false
TOOL_SPECIFIED=false
TOOL_SELECTION=""
NO_SKILL=false
NO_BUNDLES=false
AUTO_YES=false
print_usage() {
  echo "Usage: $0 [--tool=all|litellm|opencode|codex|claude|pi|opencode,codex,...] [--virtual-key=sk-...] [--api-key=KEY] [-y|--yes] [--dry-run] [--no-skill] [--no-bundles]"
  echo ""
  echo "  -y, --yes          Auto-accept all prompts (non-interactive mode)"
  echo "  --api-key=KEY      Huawei MaaS API key (alternative to HUAWEI_MAAS_API_KEY env var)"
  echo "  --tool=VAL         Tool selection: all (default), litellm, opencode, codex, claude, pi, or comma combo"
  echo "  --virtual-key=sk-… Reuse an existing opencode virtual key (skip minting)"
  echo "  --dry-run          Preview without side effects (no installs, no writes, no key validation)"
  echo "  --no-skill         Skip the companion skill (agent bundles still offered)"
  echo "  --no-bundles       Skip the agent tool bundles (REA + drawio)"
  echo "  -h, --help         Show this help and exit"
}
for arg in "$@"; do
  case "$arg" in
    --virtual-key=*)  VIRTUAL_KEY="${arg#--virtual-key=}" ;;
    --dry-run)        DRY_RUN=true ;;
    --tool=*)         TOOL_SPECIFIED=true; TOOL_SELECTION="${arg#--tool=}" ;;
    --no-skill)       NO_SKILL=true ;;
    --no-bundles)     NO_BUNDLES=true ;;
    -y|--yes)         AUTO_YES=true ;;
    --api-key=*)      HUAWEI_MAAS_API_KEY="${arg#--api-key=}" ;;
    --help|-h)        print_usage; exit 0 ;;
    *)
      print_usage
      exit 1
      ;;
  esac
done

# Export API key if set via flag (so child scripts inherit it)
if [ -n "${HUAWEI_MAAS_API_KEY:-}" ]; then
  export HUAWEI_MAAS_API_KEY
fi

# Export AUTO_YES so child scripts can check it
export AUTO_YES

# ── Version ──
PROJECT_VERSION="unknown"
if [ -f "$SCRIPT_DIR/../VERSION" ]; then
  PROJECT_VERSION=$(cat "$SCRIPT_DIR/../VERSION" | tr -d '[:space:]')
elif [ -f "$SCRIPT_DIR/VERSION" ]; then
  PROJECT_VERSION=$(cat "$SCRIPT_DIR/VERSION" | tr -d '[:space:]')
fi

# Version comparison lives in helpers/common.sh (shared version_compare).
# In the pre-clone standalone block common.sh is not yet available, so
# show_version_info degrades gracefully to a plain version display there.

# Show version info for an existing install
show_version_info() {
  local existing_dir="$1"
  local existing_version="unknown"
  if [ -f "$existing_dir/VERSION" ]; then
    existing_version=$(cat "$existing_dir/VERSION" | tr -d '[:space:]')
  fi
  if [ "$existing_version" = "unknown" ]; then
    echo -e "  ${C_DIM}Existing version: unknown (pre-v1.0.0)${C_RESET}"
  elif [ "$PROJECT_VERSION" = "unknown" ]; then
    echo -e "  ${C_DIM}Existing version: $existing_version${C_RESET}"
  elif [ "$existing_version" = "$PROJECT_VERSION" ]; then
    echo -e "  ${C_DIM}Version: $existing_version (up to date)${C_RESET}"
  elif declare -F version_compare >/dev/null 2>&1; then
    version_compare "$existing_version" "$PROJECT_VERSION" && rc=0 || rc=$?
    case $rc in
      1) echo -e "  ${C_GREEN}Update available: $existing_version → $PROJECT_VERSION${C_RESET}" ;;
      2) echo -e "  ${C_YELLOW}Local version $PROJECT_VERSION is newer than existing $existing_version${C_RESET}" ;;
    esac
  else
    # Standalone (pre-clone) fallback — no shared helper yet.
    echo -e "  ${C_DIM}Existing version: $existing_version (current: $PROJECT_VERSION)${C_RESET}"
  fi
}

# ── Standalone detection ──
# If helpers/common.sh doesn't exist, we're running outside the repo
# (e.g., curl | bash). Prompt for install dir, clone, and re-exec.
# is_interactive checks /dev/tty (not stdin) so it works under curl|bash.
is_interactive() {
  [ -c /dev/tty ] || return 1
  ( exec 3</dev/tty ) 2>/dev/null
}
# Minimal color setup (common.sh not sourced yet in standalone mode)
if [ -t 1 ]; then
  C_RESET="\033[0m"  C_BOLD="\033[1m"  C_DIM="\033[2m"
  C_RED="\033[31m"   C_GREEN="\033[32m" C_YELLOW="\033[33m"
  C_BLUE="\033[34m"  C_CYAN="\033[36m"
else
  C_RESET="" C_BOLD="" C_DIM=""
  C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_CYAN=""
fi
if [ ! -f "$SCRIPT_DIR/helpers/common.sh" ]; then
  # ── Dynamic banner (matches in-repo ╔═╗ style) ──
  _sa_text="$REPO_NAME — Standalone bootstrap"
  _sa_width=$(( ${#_sa_text} + 4 ))
  _sa_border=""
  for _i in $(seq 1 $_sa_width); do _sa_border+="═"; done
  echo ""
  echo -e "${C_BOLD}${C_CYAN}╔${_sa_border}╗${C_RESET}"
  echo -e "${C_BOLD}${C_CYAN}║  ${_sa_text}  ║${C_RESET}"
  echo -e "${C_BOLD}${C_CYAN}╚${_sa_border}╝${C_RESET}"
  echo ""

  # ── Pre-flight summary (before first prompt) ──
  echo -e "  ${C_BOLD}What:${C_RESET}  LiteLLM proxy stack fronting Huawei MaaS models for coding agents"
  echo ""
  echo -e "  ${C_BOLD}Installs:${C_RESET}"
  echo -e "    ${C_DIM}•${C_RESET} LiteLLM proxy + Prometheus + Grafana + Postgres"
  echo -e "    ${C_DIM}•${C_RESET} Coding agents: opencode, Codex, Claude Code, Pi"
  echo ""
  echo -e "  ${C_BOLD}Prerequisites:${C_RESET}"
  echo -e "    ${C_DIM}•${C_RESET} Docker + docker compose, bash 4.2+  ${C_DIM}(required)${C_RESET}"
  echo -e "    ${C_DIM}•${C_RESET} Huawei MaaS API key               ${C_DIM}(prompted if not in env)${C_RESET}"
  echo ""
  echo -e "  ${C_BOLD}Ports:${C_RESET}     4000 (LiteLLM)  9090 (Prometheus)  3000 (Grafana)  5432 (Postgres, internal)"
  echo ""

  default_parent="/home"
  if [ "$AUTO_YES" = true ]; then
    install_parent="$default_parent"
  elif is_interactive; then
    echo -n "  Where to install? [$default_parent]: "
    read -r install_parent < /dev/tty || install_parent="$default_parent"
    install_parent="${install_parent:-$default_parent}"
  else
    install_parent="$default_parent"
  fi
  target_dir="$install_parent/$REPO_NAME"
  # Headless upgrades must proceed even when `git pull --ff-only` fails, but a
  # hard reset silently discards local work — count what is lost and warn first.
  # (Standalone block: common.sh not sourced yet, so raw echo + inline colors.)
  warn_reset_loss() {
    local diverged uncommitted
    diverged=$(git rev-list --count origin/main..HEAD 2>/dev/null || echo 0)
    uncommitted=$(git status --porcelain 2>/dev/null | wc -l || true)
    diverged=$((diverged))
    uncommitted=$((uncommitted))
    if [ "$diverged" -gt 0 ] || [ "$uncommitted" -gt 0 ]; then
      echo -e "  ${C_YELLOW}⚠ Discarding $diverged local commit(s) and $uncommitted uncommitted change(s) — resetting to origin/main${C_RESET}"
    else
      echo -e "  ${C_DIM}No local commits or uncommitted changes — resetting to origin/main${C_RESET}"
    fi
  }
  # Homologate the components to the pulled repo's reviewed versions — the
  # one-liner upgrades the whole stack (repo pins + live components), not
  # just the repo files. --all applies every pending pin; a clean no-op
  # when the pull brought no pin changes.
  homologate_components() {
    if [ -x "./scripts/update.sh" ]; then
      echo ""
      echo -e "  ${C_BOLD}Homologating components to the repo's reviewed versions...${C_RESET}"
      # AUTO_YES: no nested prompts (bootstrap is the single interactive
      # surface); --no-validate: the pipeline below runs 05_validate.sh as
      # the single validation.
      AUTO_YES=true ./scripts/update.sh --all --no-validate \
        || echo -e "  ${C_YELLOW}⚠ Component homologation reported issues — continuing${C_RESET}"
    fi
  }
  if [ -d "$target_dir/.git" ]; then
    echo "  Existing install found at $target_dir"
    show_version_info "$target_dir"
    if [ "$DRY_RUN" = true ]; then
      # Dry-run must never mutate (or destroy) the repo: skip the pull and
      # the fresh-install menu; preview the currently-installed code as-is.
      # (Standalone block: common.sh not sourced yet — raw echo + inline colors.)
      echo -e "  ${C_DIM}Dry-run: would pull updates for the existing install — skipping${C_RESET}"
      cd "$target_dir"
    elif [ "$AUTO_YES" = true ]; then
      echo "  Pulling updates..."
      cd "$target_dir"
      git pull --ff-only || { warn_reset_loss; git reset --hard origin/main; }
      homologate_components
    elif is_interactive; then
      echo ""
      echo -e "  ${C_BOLD}1)${C_RESET} Pull updates (preserve existing config & data) ${C_DIM}[default]${C_RESET}"
      echo -e "  ${C_BOLD}2)${C_RESET} Fresh install (uninstall old, remove all configs & Docker data)"
      echo -ne "  ${C_BOLD}Choice${C_RESET} ${C_DIM}[1]${C_RESET}: "
      read -r existing_choice < /dev/tty || existing_choice="1"
      echo ""
      case "${existing_choice:-1}" in
        2)
          echo "  Uninstalling old installation..."
          cd "$target_dir"
          # Remove Docker stack + tool configs (not the repo yet). A failed
          # uninstall must be visible — the reclone below removes this tree,
          # and leftover Docker state would otherwise be discovered later.
          ./scripts/uninstall.sh --tool=all --docker --yes && _uninstall_rc=0 || _uninstall_rc=$?
          if [ "$_uninstall_rc" -ne 0 ]; then
            echo "  ⚠ Uninstall reported failure (rc=$_uninstall_rc) — continuing with the fresh reclone; inspect for leftover Docker state (docker ps -a, docker volume ls)."
          fi
          cd "$install_parent"
          rm -rf "$target_dir"
          echo "  Old installation removed."
          echo "  Cloning fresh..."
          git clone "$REPO_URL" "$target_dir"
          cd "$target_dir"
          ;;
        *)
          echo "  Pulling updates..."
          cd "$target_dir"
          if ! git pull --ff-only; then
            echo ""
            echo -e "  ${C_YELLOW}⚠ git pull failed.${C_RESET} Reset to origin/main? ${C_DIM}[y/N]${C_RESET}: "
            read -r reset_choice < /dev/tty || reset_choice="n"
            case "$reset_choice" in
              y|Y|yes|YES)
                echo "  Resetting to origin/main..."
                git reset --hard origin/main
                ;;
              *)
                echo "  Aborting. Please resolve git conflicts manually."
                exit 1
                ;;
            esac
          fi
          homologate_components
          ;;
      esac
    else
      echo "  Pulling updates..."
      cd "$target_dir"
      git pull --ff-only || { warn_reset_loss; git reset --hard origin/main; }
      homologate_components
    fi
  else
    if [ "$DRY_RUN" = true ]; then
      # Standalone block: common.sh not sourced yet — raw echo + inline colors.
      # A standalone dry-run can't preview anything without cloning; be honest
      # and side-effect-free.
      echo -e "  ${C_DIM}Dry-run: would clone repository to $target_dir — re-run without --dry-run to install${C_RESET}"
      exit 0
    fi
    echo "  Cloning to $target_dir..."
    git clone "$REPO_URL" "$target_dir"
    cd "$target_dir"
  fi
  BOOTSTRAP_STANDALONE=1 exec ./scripts/bootstrap.sh "$@"
fi

# ── Now in the repo — source helpers ──
LITELLM_URL="http://127.0.0.1:4000"
source "$SCRIPT_DIR/helpers/prereqs.sh"
source "$SCRIPT_DIR/helpers/common.sh"
source "$SCRIPT_DIR/helpers/models.sh"
source "$SCRIPT_DIR/helpers/versions.sh"
source "$SCRIPT_DIR/helpers/keys.sh"

# ── Refresh PATH for binaries installed by 03x scripts ──
# Installers add to .bashrc, but that only takes effect on shell restart.
# This makes opencode, bun, pi etc. findable in the current process.
refresh_path() {
  for dir in \
    "$HOME/.opencode/bin" \
    "$HOME/.bun/bin" \
    "$HOME/.local/bin" \
    "$HOME/.npm-global/bin" \
    "$HOME/.pi/agent/bin" \
    /usr/local/bin; do
    if [ -d "$dir" ] && [[ ":$PATH:" != *":$dir:"* ]]; then
      export PATH="$dir:$PATH"
    fi
  done
  # nvm: pick the default Node version if installed
  if [ -d "$HOME/.nvm/versions/node" ]; then
    local nvm_dir
    nvm_dir=""
    if command -v nvm &>/dev/null; then
      nvm_dir=$(nvm which default 2>/dev/null | xargs dirname 2>/dev/null || true)
    fi
    if [ -z "$nvm_dir" ]; then
      nvm_dir=$(ls -d "$HOME/.nvm/versions/node"/*/bin 2>/dev/null | tail -1 || true)
    fi
    if [ -n "$nvm_dir" ] && [[ ":$PATH:" != *":$nvm_dir:"* ]]; then
      export PATH="$nvm_dir:$PATH"
    fi
  fi
  # pi-node: versioned dirs
  for dir in $(ls -d "$HOME/.local/share/pi-node"/*/bin 2>/dev/null || true); do
    if [[ ":$PATH:" != *":$dir:"* ]]; then
      export PATH="$dir:$PATH"
    fi
  done
  hash -r 2>/dev/null || true
}
refresh_path

# Run a child step always non-interactive. Bootstrap's own menus above are the
# single interactive surface; AUTO_YES=true makes prereq installs auto-accept,
# 01_env auto-generate secrets, 03x skip optional prompts, and 04 install
# default bundles without its menu (opt out via --no-skill/--no-bundles).
# Standalone runs of the step scripts keep their prompts.
run_step() {
  AUTO_YES=true "$@"
}

# ── Prevent concurrent runs (flock) ──
# Dry-run creates no lock file (side-effect-free preview).
if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping bootstrap lock"
elif ! command -v flock &>/dev/null; then
  log_warn "flock not found — concurrent bootstrap protection disabled"
else
  exec 9>"$PROJECT_DIR/.bootstrap.lock"
  if ! flock -n 9; then
    log_error "Another bootstrap is already running in $PROJECT_DIR."
    log_dim "If this is stale, remove $PROJECT_DIR/.bootstrap.lock and retry."
    exit 1
  fi
fi

# ── Defaults ──
INSTALL_OPENCODE=true
INSTALL_CODEX=true
INSTALL_CLAUDE_CODE=true
INSTALL_PI=true

# ── Parse --tool= into INSTALL_* flags ──
if [ "$TOOL_SPECIFIED" = true ]; then
  if [ -z "$TOOL_SELECTION" ]; then
    log_error "--tool= requires a value (all, litellm, opencode, codex, claude, pi, or comma combo)"
    exit 1
  fi
  INSTALL_OPENCODE=false
  INSTALL_CODEX=false
  INSTALL_CLAUDE_CODE=false
  INSTALL_PI=false
  IFS=',' read -ra TOOL_PARTS <<< "$TOOL_SELECTION"
  for part in "${TOOL_PARTS[@]}"; do
    case "$part" in
      all)       INSTALL_OPENCODE=true; INSTALL_CODEX=true; INSTALL_CLAUDE_CODE=true; INSTALL_PI=true ;;
      litellm)   ;;
      opencode)  INSTALL_OPENCODE=true ;;
      codex)     INSTALL_CODEX=true ;;
      claude)    INSTALL_CLAUDE_CODE=true ;;
      pi)        INSTALL_PI=true ;;
      *)
        log_error "Unknown tool '$part' in --tool=$TOOL_SELECTION"
        log_dim "Valid values: all, litellm, opencode, codex, claude, pi (or comma-separated combo)"
        exit 1
        ;;
    esac
  done
fi

# ── Banner ──
_banner_text="oh-my-coding-maas-gateway — Bootstrap v${PROJECT_VERSION}"
_banner_width=$(( ${#_banner_text} + 4 ))
_banner_border=""
for _i in $(seq 1 $_banner_width); do _banner_border+="═"; done
echo ""
echo -e "${C_BOLD}${C_CYAN}╔${_banner_border}╗${C_RESET}"
echo -e "${C_BOLD}${C_CYAN}║  ${_banner_text}  ║${C_RESET}"
echo -e "${C_BOLD}${C_CYAN}╚${_banner_border}╝${C_RESET}"
echo ""

# ── Non-root warning ──
if [ "$(id -u)" -ne 0 ]; then
  log_info "Not running as root. Individual system installs will prompt for sudo as needed."
  log_dim "  Do NOT run the entire script as root — it would cause file ownership issues."
  echo ""
fi

# ── Install directory prompt ──
current_parent="$(dirname "$PROJECT_DIR")"
if [ "${BOOTSTRAP_STANDALONE:-}" = "1" ]; then
  # Skip prompt — already determined during standalone bootstrap
  install_parent="$current_parent"
elif [ "$AUTO_YES" = true ]; then
  install_parent="$current_parent"
elif is_interactive; then
  install_parent=$(prompt_input "Install directory (project will be in $current_parent/$REPO_NAME)" "$current_parent")
else
  install_parent="$current_parent"
fi
target_dir="$install_parent/$REPO_NAME"

if [ "$target_dir" != "$PROJECT_DIR" ]; then
  if [ -d "$target_dir/.git" ]; then
    if [ "$DRY_RUN" = true ]; then
      log_dim "Dry-run: existing install found at $target_dir — would offer switch/fresh-install; previewing it as-is"
      cd "$target_dir"
      exec ./scripts/bootstrap.sh "$@"
    fi
    log_info "Project already exists at $target_dir"
    show_version_info "$target_dir"
    echo ""
    echo -e "  ${C_BOLD}1)${C_RESET} Switch to existing (pull updates) ${C_DIM}[default]${C_RESET}"
    echo -e "  ${C_BOLD}2)${C_RESET} Fresh install (uninstall old, remove all configs & Docker data)"
    if [ "$AUTO_YES" = true ]; then
      existing_choice="1"
    elif is_interactive; then
      echo -ne "  ${C_BOLD}Choice${C_RESET} ${C_DIM}[1]${C_RESET}: "
      read -r existing_choice < /dev/tty || existing_choice="1"
    else
      existing_choice="1"
    fi
    echo ""
    case "${existing_choice:-1}" in
      2)
        log_info "Uninstalling old installation..."
        cd "$target_dir"
        # A failed uninstall must be visible — the reclone below removes
        # this tree, and leftover Docker state would otherwise be found later.
        ./scripts/uninstall.sh --tool=all --docker --yes && _uninstall_rc=0 || _uninstall_rc=$?
        if [ "$_uninstall_rc" -ne 0 ]; then
          log_warn "Uninstall reported failure (rc=$_uninstall_rc) — continuing with the fresh reclone; inspect for leftover Docker state (docker ps -a, docker volume ls)."
        fi
        cd "$install_parent"
        rm -rf "$target_dir"
        log_ok "Old installation removed."
        log_info "Cloning fresh..."
        git clone "$REPO_URL" "$target_dir"
        cd "$target_dir"
        exec ./scripts/bootstrap.sh "$@"
        ;;
      *)
        git -C "$target_dir" pull --ff-only 2>/dev/null || log_warn "git pull failed (local changes or offline) — continuing with existing code"
        cd "$target_dir"
        # Homologate the components to the pulled repo's reviewed versions —
        # the one-liner upgrades the whole stack (repo pins + live
        # components). AUTO_YES + --no-validate: no nested prompts, and the
        # re-exec'd bootstrap below runs the full pipeline (including
        # 05_validate.sh) as the single validation.
        if [ -x "./scripts/update.sh" ]; then
          log_info "Homologating components to the repo's reviewed versions..."
          AUTO_YES=true ./scripts/update.sh --all --no-validate || log_warn "Component homologation reported issues — continuing"
        fi
        exec ./scripts/bootstrap.sh "$@"
        ;;
    esac
  elif [ "$DRY_RUN" = true ]; then
    log_dim "Would clone: $REPO_URL → $target_dir"
  else
    log_info "Cloning project to $target_dir..."
    git clone "$REPO_URL" "$target_dir"
    cd "$target_dir"
    exec ./scripts/bootstrap.sh "$@"
  fi
fi

log_info "Project dir: $PROJECT_DIR"
[ "$DRY_RUN" = true ] && log_warn "DRY RUN — no changes will be made"

# ── Core prerequisites ──
# Dry-run must be side-effect-free: never install packages (mirrors 02/03x).
log_step "Core prerequisites"
if [ "$DRY_RUN" = true ]; then
  log_dim "Dry-run: skipping prerequisite installs"
else
  prereq_ensure_apt "git"     git     git     "git is needed to clone this repository and pull updates"
  prereq_ensure_apt "python3" python3 python3 "python3 is needed for config generation and validation scripts"
  prereq_ensure_apt "curl"    curl    curl    "curl is needed to download install scripts and make API calls"
  prereq_ensure_apt "jq"      jq      jq      "jq is needed to parse JSON from MaaS API and LiteLLM responses"
fi

# ── Tool selection (menu if --tool= not given) ──
if [ "$TOOL_SPECIFIED" = false ] && is_interactive && [ "$AUTO_YES" = false ]; then
  while true; do
    log_step "Select installation scope"
    echo -e "  ${C_BOLD}1)${C_RESET} Default — LiteLLM + all coding tools"
    echo -e "  ${C_BOLD}2)${C_RESET} LiteLLM only"
    echo -e "  ${C_BOLD}3)${C_RESET} LiteLLM + opencode"
    echo -e "  ${C_BOLD}4)${C_RESET} LiteLLM + Codex"
    echo -e "  ${C_BOLD}5)${C_RESET} LiteLLM + Claude Code"
    echo -e "  ${C_BOLD}6)${C_RESET} LiteLLM + Pi"
    echo -e "  ${C_BOLD}7)${C_RESET} Custom — toggle each component"
    echo -e "  ${C_DIM}Or combine: 3,5 (LiteLLM + opencode + Claude Code)${C_RESET}"
    echo -ne "  ${C_BOLD}Choice${C_RESET} ${C_DIM}[1]${C_RESET}: "
    choice=""
    read -r choice < /dev/tty || choice="1"
    choice="${choice//[[:space:]]/}"
    choice="${choice:-1}"
    # Accept a single option or a comma-separated combo (e.g. 1,3,5).
    if ! [[ "$choice" =~ ^[1-7](,[1-7])*$ ]]; then
      log_warn "Invalid choice: '${choice}'. Please enter 1-7, or a comma-separated combo like 3,5."
      continue
    fi
    # Start from nothing selected, then union in each chosen option's preset.
    INSTALL_OPENCODE=false; INSTALL_CODEX=false; INSTALL_CLAUDE_CODE=false; INSTALL_PI=false
    _custom=false
    IFS=',' read -ra _opts <<< "$choice"
    for _opt in "${_opts[@]}"; do
      case "$_opt" in
        1) INSTALL_OPENCODE=true;  INSTALL_CODEX=true;  INSTALL_CLAUDE_CODE=true;  INSTALL_PI=true ;;
        2) ;;
        3) INSTALL_OPENCODE=true ;;
        4) INSTALL_CODEX=true ;;
        5) INSTALL_CLAUDE_CODE=true ;;
        6) INSTALL_PI=true ;;
        7) _custom=true ;;
      esac
    done
    if [ "$_custom" = true ]; then
      log_dim "Custom selection (LiteLLM is always installed):"
      if prompt_yesno "Install opencode?" y; then INSTALL_OPENCODE=true; else INSTALL_OPENCODE=false; fi
      if prompt_yesno "Install Codex?" y; then INSTALL_CODEX=true; else INSTALL_CODEX=false; fi
      if prompt_yesno "Install Claude Code?" y; then INSTALL_CLAUDE_CODE=true; else INSTALL_CLAUDE_CODE=false; fi
      if prompt_yesno "Install Pi?" y; then INSTALL_PI=true; else INSTALL_PI=false; fi
    fi

    # ── Agent bundles: an explicit choice, not a silent rider ──
    # The bundles (companion skill + REA + drawio) install with step 04's
    # defaults; without this prompt an interactive user never chooses them
    # (the --no-skill/--no-bundles opt-outs are CLI flags the menu flow
    # never shows). Per-iteration: a retry after "Let's try again" re-asks.
    # Explicit CLI flags keep winning: a "yes" never re-enables a
    # component opted out by flag; a "no" skips everything not already
    # skipped.
    _bundle_parts="companion skill + REA + drawio"
    [ "$NO_SKILL" = true ] && _bundle_parts="REA + drawio"
    _bundles=true
    if [ "$NO_BUNDLES" = true ]; then
      _bundles=false          # the explicit CLI opt-out wins
    elif [ "$INSTALL_OPENCODE" = true ] || [ "$INSTALL_CODEX" = true ] || [ "$INSTALL_CLAUDE_CODE" = true ] || [ "$INSTALL_PI" = true ]; then
      echo ""
      if prompt_yesno "Install agent bundles (${_bundle_parts})? " y; then
        _bundles=true
      else
        _bundles=false
      fi
    else
      _bundles=false          # no coding tools → nothing to install into
    fi

    # ── Show selected scope ──
    echo ""
    log_info "Installation scope:"
    _yes() { echo -e "${C_GREEN}yes${C_RESET}"; }
    _no()  { echo -e "${C_DIM}no${C_RESET}"; }
    printf "    ${C_DIM}%-14s${C_RESET} %s\n" "LiteLLM:"      "yes (always)"
    printf "    ${C_DIM}%-14s${C_RESET} %s\n" "opencode:"     "$([ "$INSTALL_OPENCODE" = true ] && _yes || _no)"
    printf "    ${C_DIM}%-14s${C_RESET} %s\n" "Codex:"        "$([ "$INSTALL_CODEX" = true ] && _yes || _no)"
    printf "    ${C_DIM}%-14s${C_RESET} %s\n" "Claude Code:"  "$([ "$INSTALL_CLAUDE_CODE" = true ] && _yes || _no)"
    printf "    ${C_DIM}%-14s${C_RESET} %s\n" "Pi:"           "$([ "$INSTALL_PI" = true ] && _yes || _no)"
    # Bundles reflect the explicit prompt above (or the --no-* flags).
    if [ "$_bundles" = true ]; then
      if [ "$NO_SKILL" = true ]; then
        printf "    ${C_DIM}%-14s${C_RESET} %b\n" "Agent bundles:" "yes — REA + drawio (companion skill skipped: --no-skill)"
      else
        printf "    ${C_DIM}%-14s${C_RESET} %b\n" "Agent bundles:" "yes — companion skill + REA + drawio (installs Node 22 if missing)"
      fi
    else
      printf "    ${C_DIM}%-14s${C_RESET} %b\n" "Agent bundles:" "${C_DIM}no${C_RESET}"
    fi

    # ── Selection-driven prerequisite summary (prereq → needed by) ──
    log_dim "Prerequisites to install (as needed):"
    echo ""

    CURL_TOOLS="bootstrap, litellm, validate"
    JQ_TOOLS="bootstrap, validate"
    [ "$INSTALL_OPENCODE" = true ]   && CURL_TOOLS+=", opencode"  && JQ_TOOLS+=", opencode"
    [ "$INSTALL_CODEX" = true ]      && CURL_TOOLS+=", codex"     && JQ_TOOLS+=", codex"
    [ "$INSTALL_CLAUDE_CODE" = true ] && CURL_TOOLS+=", claude"   && JQ_TOOLS+=", claude"
    [ "$INSTALL_PI" = true ]         && CURL_TOOLS+=", pi"        && JQ_TOOLS+=", pi"

    NPM_TOOLS=""
    [ "$INSTALL_CODEX" = true ]       && NPM_TOOLS="codex"
    [ "$INSTALL_CLAUDE_CODE" = true ] && NPM_TOOLS="${NPM_TOOLS:+$NPM_TOOLS, }claude"

    printf "    ${C_DIM}%-14s %s${C_RESET}\n" "git"          "— bootstrap, env"
    printf "    ${C_DIM}%-14s %s${C_RESET}\n" "python3"      "— bootstrap, env"
    printf "    ${C_DIM}%-14s %s${C_RESET}\n" "curl"         "— $CURL_TOOLS"
    printf "    ${C_DIM}%-14s %s${C_RESET}\n" "jq"           "— $JQ_TOOLS"
    printf "    ${C_DIM}%-14s %s${C_RESET}\n" "docker"       "— litellm"
    [ "$INSTALL_OPENCODE" = true ]    && printf "    ${C_DIM}%-14s %s${C_RESET}\n" "bun"        "— opencode"
    [ -n "$NPM_TOOLS" ]               && printf "    ${C_DIM}%-14s %s${C_RESET}\n" "npm/node"   "— $NPM_TOOLS"
    [ "$INSTALL_CODEX" = true ]       && printf "    ${C_DIM}%-14s %s${C_RESET}\n" "bubblewrap" "— codex"
    if [ "$_bundles" = true ]; then
      printf "    ${C_DIM}%-14s %s${C_RESET}\n" "node" "— agent bundles (>=22.23.4)"
    fi

    # ── Confirm selection before proceeding ──
    echo ""
    if prompt_yesno "Proceed with this selection?" y; then
      # Commit the bundle choice only on the accepted selection: "no"
      # skips everything 04 would install (the companion skill rides
      # --no-skill, REA + drawio ride --no-bundles).
      [ "$_bundles" = false ] && { NO_BUNDLES=true; NO_SKILL=true; }
      break
    fi
    log_info "Let's try again."
  done
fi

# ── Show scope for non-interactive mode (--tool= given) ──
if [ "$TOOL_SPECIFIED" = true ] || ! is_interactive; then
  echo ""
  log_info "Installation scope:"
  _yes() { echo -e "${C_GREEN}yes${C_RESET}"; }
  _no()  { echo -e "${C_DIM}no${C_RESET}"; }
  printf "    ${C_DIM}%-14s${C_RESET} %s\n" "LiteLLM:"      "yes (always)"
  printf "    ${C_DIM}%-14s${C_RESET} %s\n" "opencode:"     "$([ "$INSTALL_OPENCODE" = true ] && _yes || _no)"
  printf "    ${C_DIM}%-14s${C_RESET} %s\n" "Codex:"        "$([ "$INSTALL_CODEX" = true ] && _yes || _no)"
  printf "    ${C_DIM}%-14s${C_RESET} %s\n" "Claude Code:"  "$([ "$INSTALL_CLAUDE_CODE" = true ] && _yes || _no)"
  printf "    ${C_DIM}%-14s${C_RESET} %s\n" "Pi:"           "$([ "$INSTALL_PI" = true ] && _yes || _no)"
  if [ "$NO_BUNDLES" = true ]; then
    printf "    ${C_DIM}%-14s${C_RESET} %b\n" "Agent bundles:" "${C_DIM}no (--no-bundles)${C_RESET}"
  else
    printf "    ${C_DIM}%-14s${C_RESET} %b\n" "Agent bundles:" "companion skill + REA + drawio (installed by step 04 — opt out with --no-bundles; installs Node 22 if missing)"
  fi
fi
echo ""

# ── MaaS API key (bootstrap-level; collect before Step 01) ──
# 01_env.sh hard-fails non-interactively when no key is available, so resolve
# the key here — before any pipeline step runs — with the same precedence:
# --api-key=/env (already exported) > existing .env > interactive prompt > fail.
# A placeholder (--api-key=xxx / change-me / your-) fails fast instead of being
# rejected mid-pipeline by 01_env — except in dry-run, which never fails.
if [ -n "${HUAWEI_MAAS_API_KEY:-}" ] && { [[ "$HUAWEI_MAAS_API_KEY" == *"change-me"* ]] || [[ "$HUAWEI_MAAS_API_KEY" == *"your-"* ]] || [[ "$HUAWEI_MAAS_API_KEY" == *"xxx"* ]]; }; then
  if [ "$DRY_RUN" = true ]; then
    log_dim "Dry-run: HUAWEI_MAAS_API_KEY looks like a placeholder — would require a real key"
  else
    log_error "HUAWEI_MAAS_API_KEY has a placeholder value — refusing to use."
    log_dim "  Provide the real Huawei MaaS API key via --api-key=KEY or the HUAWEI_MAAS_API_KEY env var."
    exit 1
  fi
fi
if [ -z "${HUAWEI_MAAS_API_KEY:-}" ]; then
  _env_key=""
  if [ -f "$PROJECT_DIR/.env" ]; then
    _env_key=$(sed -n 's/^HUAWEI_MAAS_API_KEY="*\([^"]*\).*/\1/p' "$PROJECT_DIR/.env" 2>/dev/null | head -1 || true)
  fi
  if [ -n "$_env_key" ]; then
    if [ "$DRY_RUN" != true ] && { [[ "$_env_key" == *"change-me"* ]] || [[ "$_env_key" == *"your-"* ]] || [[ "$_env_key" == *"xxx"* ]]; }; then
      log_error "HUAWEI_MAAS_API_KEY in .env has a placeholder value — refusing to use."
      log_dim "  Update HUAWEI_MAAS_API_KEY in $PROJECT_DIR/.env to the real key."
      exit 1
    fi
    log_dim "MaaS API key: preserved from existing .env"
  elif [ "$DRY_RUN" = true ]; then
    log_dim "Dry-run: would require a Huawei MaaS API key (--api-key=, env var, or interactive prompt)"
  elif is_interactive && [ "$AUTO_YES" = false ]; then
    _maas_base="https://api-ap-southeast-1.modelarts-maas.com/openai/v1"
    if [ -f "$PROJECT_DIR/.env" ]; then
      _env_base=$(sed -n 's/^HUAWEI_MAAS_API_BASE="*\([^"]*\).*/\1/p' "$PROJECT_DIR/.env" 2>/dev/null | head -1 || true)
      [ -n "$_env_base" ] && _maas_base="$_env_base"
    fi
    while true; do
      echo ""
      HUAWEI_MAAS_API_KEY=$(prompt_input "Enter Huawei MaaS API key ($_maas_base)" "")
      if [ -z "$HUAWEI_MAAS_API_KEY" ]; then
        log_warn "Key cannot be empty. Please try again."
        continue
      fi
      log_info "Validating key..."
      validate_maas_key "$HUAWEI_MAAS_API_KEY" "$_maas_base" && _krc=0 || _krc=$?
      case "$_krc" in
        0) log_ok "Key validated."; break ;;
        1) log_warn "Key rejected by MaaS API (invalid). Please try again."; continue ;;
        2) log_warn "Cannot reach MaaS endpoint (may be transient). Accepting key."; break ;;
      esac
    done
    export HUAWEI_MAAS_API_KEY
  else
    log_error "HUAWEI_MAAS_API_KEY is required. Use --api-key=KEY, set the env var, or run interactively."
    exit 1
  fi
fi

# ── Step 01: Environment & secrets ──
if [ "$DRY_RUN" = true ]; then
  log_step "Step 01: Environment & secrets"
  log_dim "Would run: scripts/01_env.sh"
else
  log_desc "Setting up environment variables, secrets, and .env file"
  run_step "$SCRIPT_DIR/01_env.sh"
  log_done "Environment configured — .env written with MaaS key and secrets"
fi

# ── Step 02: LiteLLM proxy + observability ──
if [ "$DRY_RUN" = true ]; then
  log_step "Step 02: LiteLLM proxy + observability"
  log_dim "Would run: scripts/02_litellm.sh"
else
  log_desc "Deploying LiteLLM proxy, Docker containers, and observability stack"
  run_step "$SCRIPT_DIR/02_litellm.sh"
  log_done "LiteLLM proxy running — ${#MODELS[@]} models, Grafana + Prometheus active"
fi

# ── Step 03a: opencode (optional) ──
if [ "$INSTALL_OPENCODE" = true ]; then
  OPENCODE_ARGS=()
  [ -n "$VIRTUAL_KEY" ] && OPENCODE_ARGS+=("--virtual-key=$VIRTUAL_KEY")
  if [ "$DRY_RUN" = true ]; then
    log_step "Step 03a: opencode"
    if [ ${#OPENCODE_ARGS[@]} -gt 0 ]; then
      log_dim "Would run: scripts/03a_opencode.sh ${OPENCODE_ARGS[*]}"
    else
      log_dim "Would run: scripts/03a_opencode.sh"
    fi
  else
    log_desc "Installing opencode + oh-my-opencode-slim plugin"
    run_step "$SCRIPT_DIR/03a_opencode.sh" ${OPENCODE_ARGS[@]+"${OPENCODE_ARGS[@]}"}
    log_done "opencode configured — LiteLLM provider, 2 presets, 8 agents"
    refresh_path
  fi
else
  log_dim "(skipping opencode)"
fi

# ── Step 03b: Codex CLI (optional) ──
if [ "$INSTALL_CODEX" = true ]; then
  if [ "$DRY_RUN" = true ]; then
    log_step "Step 03b: Codex CLI"
    log_dim "Would run: scripts/03b_codex.sh"
  else
    log_desc "Installing Codex CLI and configuring LiteLLM virtual key"
    run_step "$SCRIPT_DIR/03b_codex.sh"
    log_done "Codex CLI configured — LiteLLM virtual key minted"
  fi
else
  log_dim "(skipping Codex CLI)"
fi

# ── Step 03c: Claude Code CLI (optional) ──
if [ "$INSTALL_CLAUDE_CODE" = true ]; then
  if [ "$DRY_RUN" = true ]; then
    log_step "Step 03c: Claude Code CLI"
    log_dim "Would run: scripts/03c_claude_code.sh"
  else
    log_desc "Installing Claude Code CLI and configuring LiteLLM virtual key"
    run_step "$SCRIPT_DIR/03c_claude_code.sh"
    log_done "Claude Code CLI configured — LiteLLM virtual key minted"
  fi
else
  log_dim "(skipping Claude Code CLI)"
fi

# ── Step 03d: Pi agent (optional) ──
if [ "$INSTALL_PI" = true ]; then
  if [ "$DRY_RUN" = true ]; then
    log_step "Step 03d: Pi agent"
    log_dim "Would run: scripts/03d_pi.sh"
  else
    log_desc "Installing Pi coding agent and configuring LiteLLM virtual key"
    run_step "$SCRIPT_DIR/03d_pi.sh"
    log_done "Pi agent configured — LiteLLM virtual key minted"
    refresh_path
  fi
else
  log_dim "(skipping Pi agent)"
fi

# ── Step 04: Agent skills & MCP bundles ──
# Pass the same tool scope the validator uses: --skip-<tool> for tools not
# selected this run. --no-skill skips only the companion skill; --no-bundles
# additionally disables the REA + drawio bundles.
SKILL_ARGS=()
[ "$INSTALL_OPENCODE" = false ]    && SKILL_ARGS+=("--skip-opencode")
[ "$INSTALL_CODEX" = false ]       && SKILL_ARGS+=("--skip-codex")
[ "$INSTALL_CLAUDE_CODE" = false ] && SKILL_ARGS+=("--skip-claude-code")
[ "$INSTALL_PI" = false ]          && SKILL_ARGS+=("--skip-pi")
[ "$NO_SKILL" = true ]             && SKILL_ARGS+=("--no-skill")
[ "$NO_BUNDLES" = true ]           && SKILL_ARGS+=("--no-rea" "--no-drawio")
if [ "$DRY_RUN" = true ]; then
  log_step "Step 04: Agent skills & MCP bundles"
  if [ ${#SKILL_ARGS[@]} -gt 0 ]; then
    log_dim "Would run: scripts/04_skills_mcps.sh ${SKILL_ARGS[*]}"
  else
    log_dim "Would run: scripts/04_skills_mcps.sh"
  fi
  SKILL_RC=0
else
  log_desc "Installing agent skills and tool bundles (companion skill + REA + drawio)"
  set +e
  run_step "$SCRIPT_DIR/04_skills_mcps.sh" ${SKILL_ARGS[@]+"${SKILL_ARGS[@]}"}
  SKILL_RC=$?
  set -e
  case "$SKILL_RC" in
    0) log_done "Agent skills & bundles installed" ;;
    3) log_warn "Agent skills step done — bundles completed with issues (see above)" ;;
    *) log_warn "Agent skills & bundles completed with issues (see above)" ;;
  esac
fi

# ── Step 05: Validate ──
VALIDATE_ARGS=()
[ "$INSTALL_OPENCODE" = false ]    && VALIDATE_ARGS+=("--skip-opencode")
[ "$INSTALL_CODEX" = false ]       && VALIDATE_ARGS+=("--skip-codex")
[ "$INSTALL_CLAUDE_CODE" = false ] && VALIDATE_ARGS+=("--skip-claude-code")
[ "$INSTALL_PI" = false ]          && VALIDATE_ARGS+=("--skip-pi")
[ "$NO_BUNDLES" = true ]           && VALIDATE_ARGS+=("--skip-bundles")
if [ "$DRY_RUN" = true ]; then
  log_step "Step 05: Validate"
  if [ ${#VALIDATE_ARGS[@]} -gt 0 ]; then
    log_dim "Would run: scripts/05_validate.sh ${VALIDATE_ARGS[*]}"
  else
    log_dim "Would run: scripts/05_validate.sh"
  fi
  VALIDATE_RC=0
else
  log_desc "Running end-to-end validation of all components"
  set +e
  run_step "$SCRIPT_DIR/05_validate.sh" ${VALIDATE_ARGS[@]+"${VALIDATE_ARGS[@]}"}
  VALIDATE_RC=$?
  set -e
  if [ "$VALIDATE_RC" -eq 0 ]; then
    log_done "Validation passed — all components verified"
  else
    log_warn "Validation completed with failures"
  fi
fi

# ── Summary ──
echo ""
if [ "$VALIDATE_RC" -eq 0 ] && [ "$SKILL_RC" -eq 0 ]; then
  echo -e "${C_BOLD}${C_GREEN}  ✓ Bootstrap complete${C_RESET}"
elif [ "$VALIDATE_RC" -ne 0 ]; then
  echo -e "${C_BOLD}${C_YELLOW}  ⚠ Bootstrap completed with validation failures${C_RESET}"
elif [ "$SKILL_RC" -eq 3 ]; then
  echo -e "${C_BOLD}${C_YELLOW}  ⚠ Bootstrap completed with agent-bundle issues (REA/drawio — see step 04 output)${C_RESET}"
else
  echo -e "${C_BOLD}${C_YELLOW}  ⚠ Bootstrap completed with skill/bundle-install failures${C_RESET}"
fi
show_installed_versions "$PROJECT_DIR"
printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Project dir:"       "$PROJECT_DIR"
printf "  ${C_DIM}%-20s${C_RESET} %s\n" "LiteLLM proxy:"     "$LITELLM_URL"
printf "  ${C_DIM}%-20s${C_RESET} %s\n" "LiteLLM Admin UI:"  "${LITELLM_URL}/ui"
printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Grafana:"           "http://127.0.0.1:3000 (login: admin / password from .env)"
printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Prometheus:"        "http://127.0.0.1:9090"

if [ "$INSTALL_OPENCODE" = true ] && [ -f "$HOME/.config/opencode/opencode.json" ]; then
  printf "  ${C_DIM}%-20s${C_RESET} %s\n" "opencode config:"   "~/.config/opencode/opencode.json"
  FINAL_VK=$(strip_jsonc "$HOME/.config/opencode/opencode.json" 2>/dev/null \
    | jq -r '.provider.LiteLLM.options.apiKey // empty' 2>/dev/null || true)
  [ -n "$FINAL_VK" ] && printf "  ${C_DIM}%-20s${C_RESET} %s\n" "opencode key:"      "$(mask_key "$FINAL_VK")"
fi
if [ "$INSTALL_CODEX" = true ] && [ -f "$HOME/.codex/.env" ]; then
  printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Codex CLI config:"   "~/.codex/config.toml"
  CODEX_VK=$(sed -n 's/^LITELLM_CODEX_API_KEY=\(.*\)/\1/p' "$HOME/.codex/.env" 2>/dev/null || true)
  [ -n "$CODEX_VK" ] && printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Codex CLI key:"      "$(mask_key "$CODEX_VK")"
fi
if [ "$INSTALL_CLAUDE_CODE" = true ] && [ -f "$HOME/.claude/settings.json" ]; then
  printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Claude Code config:" "~/.claude/settings.json"
  CLAUDE_VK=$(jq -r '.env.ANTHROPIC_AUTH_TOKEN // .env.ANTHROPIC_API_KEY // empty' "$HOME/.claude/settings.json" 2>/dev/null || true)
  [ -n "$CLAUDE_VK" ] && printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Claude Code key:"    "$(mask_key "$CLAUDE_VK")"
fi
if [ "$INSTALL_PI" = true ] && [ -f "$HOME/.pi/agent/models.json" ]; then
  printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Pi config:"         "~/.pi/agent/models.json"
  PI_VK=$(jq -r '.providers.LiteLLM.apiKey // empty' "$HOME/.pi/agent/models.json" 2>/dev/null || true)
  [ -n "$PI_VK" ] && printf "  ${C_DIM}%-20s${C_RESET} %s\n" "Pi key:"              "$(mask_key "$PI_VK")"
fi

echo ""
echo -e "  ${C_BOLD}Next steps:${C_RESET}"
echo -e "  ${C_DIM}Restart your terminal (or run: exec \"\$SHELL\") for newly installed tools to appear on PATH.${C_RESET}"
echo ""
[ "$INSTALL_OPENCODE" = true ] && printf "    ${C_DIM}%-12s${C_RESET} %b\n" "opencode:"  "${C_CYAN}opencode${C_RESET}"
[ "$INSTALL_CODEX" = true ] && printf "    ${C_DIM}%-12s${C_RESET} %b\n" "Codex:"     "${C_CYAN}codex${C_RESET}"
[ "$INSTALL_CLAUDE_CODE" = true ] && printf "    ${C_DIM}%-12s${C_RESET} %b\n" "Claude:"    "${C_CYAN}claude --bare${C_RESET}"
[ "$INSTALL_PI" = true ] && printf "    ${C_DIM}%-12s${C_RESET} %b\n" "Pi:"        "${C_CYAN}pi${C_RESET}"
echo ""
echo -e "  ${C_DIM}Stack updates: re-run the one-liner — it pulls the repo and homologates${C_RESET}"
echo -e "  ${C_DIM}every component to the reviewed versions; ./scripts/update.sh --check shows the${C_RESET}"
echo -e "  ${C_DIM}state anytime.${C_RESET}"
echo ""

echo ""
echo -e "  ${C_DIM}Tip: If you shared your MaaS API key with a coding agent or CI system,"
echo -e "  consider rotating it at https://console.huaweicloud.com/modelarts/ to stay secure.${C_RESET}"

if [ "$VALIDATE_RC" -ne 0 ]; then
  exit "$VALIDATE_RC"
fi
exit "$SKILL_RC"
