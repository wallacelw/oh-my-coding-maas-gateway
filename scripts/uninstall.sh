#!/usr/bin/env bash
# uninstall.sh — Remove oh-my-coding-maas-gateway artifacts
#
# Usage:
#   ./scripts/uninstall.sh                      # interactive menu
#   ./scripts/uninstall.sh --tool=opencode      # remove one agent
#   ./scripts/uninstall.sh --tool=opencode,codex  # remove subset
#   ./scripts/uninstall.sh --tool=all           # remove all agent configs
#   ./scripts/uninstall.sh --docker             # remove Docker stack
#   ./scripts/uninstall.sh --repo               # remove repo (incl. .env, configs)
#   ./scripts/uninstall.sh --all                # everything
#   ./scripts/uninstall.sh --bundles --tool=all # remove only REA/drawio bundle artifacts
#   ./scripts/uninstall.sh --dry-run            # show what would be removed
#   ./scripts/uninstall.sh --yes                # skip confirmation
#
# Order: agents → Docker → repo (repo last, can't continue after self-delete).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

source "$SCRIPT_DIR/helpers/common.sh"
source "$SCRIPT_DIR/helpers/skills.sh"
source "$SCRIPT_DIR/helpers/mcp.sh"

# ── Removal helpers (defined early so --bundles can use them) ──
remove_path() {
  local path="$1" label="$2"
  if [ -e "$path" ]; then
    if [ "$DRY_RUN" = true ]; then
      log_dim "  Would remove: $path"
    else
      rm -rf "$path"
      log_ok "Removed $label: $path"
    fi
  fi
}

remove_glob() {
  local pattern="$1" label="$2"
  local dir base count
  dir=$(dirname "$pattern")
  base=$(basename "$pattern")
  count=$(find "$dir" -maxdepth 1 -name "$base" 2>/dev/null | wc -l || true)
  if [ "$count" -gt 0 ]; then
    if [ "$DRY_RUN" = true ]; then
      find "$dir" -maxdepth 1 -name "$base" 2>/dev/null | while IFS= read -r f; do
        log_dim "  Would remove: $f"
      done
    else
      find "$dir" -maxdepth 1 -name "$base" -exec rm -rf {} + 2>/dev/null || true
      log_ok "Removed $count $label backup(s)"
    fi
  fi
}

# ── Defaults ──
REMOVE_OPENCODE=false
REMOVE_CODEX=false
REMOVE_CLAUDE=false
REMOVE_PI=false
REMOVE_DOCKER=false
REMOVE_REPO=false
DRY_RUN=false
SKIP_CONFIRM=false
TOOL_SPECIFIED=false
BUNDLES_ONLY=false

# ── Parse args ──
while [ $# -gt 0 ]; do
  case "$1" in
    --tool=*)
      TOOL_SPECIFIED=true
      val="${1#--tool=}"
      if [ -z "$val" ]; then
        log_error "--tool= requires a value (opencode, codex, claude, pi, all, or comma combo)"
        exit 1
      fi
      if [ "$val" = "all" ]; then
        REMOVE_OPENCODE=true; REMOVE_CODEX=true
        REMOVE_CLAUDE=true; REMOVE_PI=true
      else
        IFS=',' read -ra tools <<< "$val"
        for t in "${tools[@]}"; do
          case "$t" in
            opencode)  REMOVE_OPENCODE=true ;;
            codex)     REMOVE_CODEX=true ;;
            claude)    REMOVE_CLAUDE=true ;;
            pi)        REMOVE_PI=true ;;
            *) log_error "Unknown tool: $t"; exit 1 ;;
          esac
        done
      fi
      ;;
    --docker)    REMOVE_DOCKER=true ;;
    --repo)      REMOVE_REPO=true ;;
    --bundles)   BUNDLES_ONLY=true ;;
    --all)
      REMOVE_OPENCODE=true; REMOVE_CODEX=true
      REMOVE_CLAUDE=true; REMOVE_PI=true
      REMOVE_DOCKER=true; REMOVE_REPO=true
      ;;
    --dry-run)   DRY_RUN=true ;;
    --yes|-y)    SKIP_CONFIRM=true ;;
    --help|-h)
      cat <<'USAGE'
uninstall.sh — Remove oh-my-coding-maas-gateway artifacts

Usage:
  ./scripts/uninstall.sh                      # interactive menu
  ./scripts/uninstall.sh --tool=opencode      # remove one agent
  ./scripts/uninstall.sh --tool=opencode,codex  # remove subset
  ./scripts/uninstall.sh --tool=all           # remove all agent configs
  ./scripts/uninstall.sh --docker             # remove Docker stack
  ./scripts/uninstall.sh --repo               # remove repo (incl. .env, configs)
  ./scripts/uninstall.sh --all                # everything
  ./scripts/uninstall.sh --bundles --tool=all # remove only REA/drawio bundle artifacts
  ./scripts/uninstall.sh --dry-run            # show what would be removed
  ./scripts/uninstall.sh --yes                # skip confirmation

Order: agents → Docker → repo (repo last, can't continue after self-delete).
USAGE
      exit 0
      ;;
    *) log_error "Unknown option: $1"; exit 1 ;;
  esac
  shift
done

# --bundles is bundles-only mode; combining it with --docker/--repo/--all is
# ambiguous (bundles touch neither the Docker stack nor the repo) — reject early.
if [ "$BUNDLES_ONLY" = true ] && { [ "$REMOVE_DOCKER" = true ] || [ "$REMOVE_REPO" = true ]; }; then
  log_error "--bundles cannot be combined with --docker/--repo/--all (bundles-only mode — use --tool=all for every agent's bundles)"
  exit 1
fi

# ── Bundle-only removal path (--bundles --tool=...) ──
# Removes just the agent tool bundles (REA + drawio MCP registrations and skill
# dirs) for the selected tools, leaving binaries/configs intact.
if [ "$BUNDLES_ONLY" = true ]; then
  if [ "$TOOL_SPECIFIED" = false ]; then
    log_error "--bundles requires --tool=<opencode|codex|claude|pi|all>"
    exit 1
  fi
  BUNDLE_TOOLS=""
  [ "$REMOVE_OPENCODE" = true ] && BUNDLE_TOOLS+="opencode "
  [ "$REMOVE_CODEX" = true ]    && BUNDLE_TOOLS+="codex "
  [ "$REMOVE_CLAUDE" = true ]   && BUNDLE_TOOLS+="claude "
  [ "$REMOVE_PI" = true ]       && BUNDLE_TOOLS+="pi "
  log_step "Removing agent tool bundles"
  [ "$DRY_RUN" = true ] && log_dim "(dry-run — nothing will be deleted)"
  for _bt in $BUNDLE_TOOLS; do
    if [ "$DRY_RUN" = true ]; then
      log_dim "  Would remove REA + drawio registrations/skills from $_bt"
    else
      "mcp_unregister_$_bt" drawio 2>/dev/null || true
      "mcp_unregister_$_bt" rea 2>/dev/null || true
      bundle_uninstall_one "$_bt" drawio 2>/dev/null || true
      bundle_uninstall_one "$_bt" reverse-engineer-anything 2>/dev/null || true
      log_ok "Removed agent bundles from $_bt"
    fi
  done
  # The bundle pass rewrites configs (unregister → backup-then-write), leaving
  # fresh credential-bearing .bak.* files behind — clean them for processed tools.
  [ "$REMOVE_OPENCODE" = true ] && remove_glob "$HOME/.config/opencode/opencode.json.bak.*" "opencode config backups"
  [ "$REMOVE_CODEX" = true ]    && remove_glob "$HOME/.codex/config.toml.bak.*" "codex config backups"
  [ "$REMOVE_CLAUDE" = true ]   && remove_glob "$HOME/.claude.json.bak.*" "claude global config backups"
  [ "$REMOVE_PI" = true ]       && remove_glob "$HOME/.pi/agent/mcp.json.bak.*" "pi MCP config backups"
  # Global bundle cleanup only when every agent is selected.
  if [ "$REMOVE_OPENCODE" = true ] && [ "$REMOVE_CODEX" = true ] && [ "$REMOVE_CLAUDE" = true ] && [ "$REMOVE_PI" = true ]; then
    if [ "$DRY_RUN" = true ]; then
      log_dim "  Would run: rea uninstall (global) + npm uninstall -g rea-agents @drawio/mcp"
      log_dim "  Would remove: ~/.agents/skills/reverse-engineer-anything (shared REA skill; empty parent dir)"
    else
      command -v rea &>/dev/null && { timeout 120 rea uninstall 2>/dev/null || true; } || true
      command -v npm &>/dev/null && npm uninstall -g rea-agents @drawio/mcp 2>/dev/null || true
      # Belt-and-braces (mirrors the full-uninstall path below): rea
      # uninstall normally covers this, but the dir orphans when the rea
      # binary is already gone. remove_path no-ops when absent.
      remove_path "$HOME/.agents/skills/reverse-engineer-anything" "shared REA skill"
      rmdir "$HOME/.agents/skills" 2>/dev/null || true
    fi
  fi
  # NodeSource Node is intentionally left installed — it is a shared runtime.
  log_dim "NodeSource Node (if installed for bundles) is left in place (shared runtime)"
  echo ""
  log_ok "Bundle removal complete."
  exit 0
fi

# ── Interactive menu (no flags) ──
if [ "$TOOL_SPECIFIED" = false ] \
   && [ "$REMOVE_DOCKER" = false ] \
   && [ "$REMOVE_REPO" = false ]; then
  if is_interactive; then
    echo ""
    log_step "Select what to uninstall"
    echo ""
    echo -e "  ${C_BOLD}1)${C_RESET} opencode"
    echo -e "  ${C_BOLD}2)${C_RESET} Codex CLI"
    echo -e "  ${C_BOLD}3)${C_RESET} Claude Code CLI"
    echo -e "  ${C_BOLD}4)${C_RESET} Pi agent"
    echo -e "  ${C_BOLD}5)${C_RESET} All coding agents (binaries + configs)"
    echo -e "  ${C_BOLD}6)${C_RESET} Docker stack (containers + volumes + images)"
    echo -e "  ${C_BOLD}7)${C_RESET} Everything (agents + Docker + repo)"
    echo -e "  ${C_DIM}Or combine: 1,2,6 (opencode + codex + Docker)${C_RESET}"
    echo ""
    echo -n "  Choice: "
    read -r choice < /dev/tty || choice=""
    echo ""
    case "$choice" in
      1) REMOVE_OPENCODE=true ;;
      2) REMOVE_CODEX=true ;;
      3) REMOVE_CLAUDE=true ;;
      4) REMOVE_PI=true ;;
      5) REMOVE_OPENCODE=true; REMOVE_CODEX=true; REMOVE_CLAUDE=true; REMOVE_PI=true ;;
      6) REMOVE_DOCKER=true ;;
      7) REMOVE_OPENCODE=true; REMOVE_CODEX=true; REMOVE_CLAUDE=true; REMOVE_PI=true
         REMOVE_DOCKER=true; REMOVE_REPO=true ;;
      *)
        # Parse comma-separated numbers
        IFS=',' read -ra nums <<< "$choice"
        for n in ${nums[@]+"${nums[@]}"}; do
          case "$n" in
            1) REMOVE_OPENCODE=true ;;
            2) REMOVE_CODEX=true ;;
            3) REMOVE_CLAUDE=true ;;
            4) REMOVE_PI=true ;;
            5) REMOVE_OPENCODE=true; REMOVE_CODEX=true; REMOVE_CLAUDE=true; REMOVE_PI=true ;;
            6) REMOVE_DOCKER=true ;;
            7) REMOVE_OPENCODE=true; REMOVE_CODEX=true; REMOVE_CLAUDE=true; REMOVE_PI=true
               REMOVE_DOCKER=true; REMOVE_REPO=true ;;
            *) log_warn "Ignoring invalid choice: $n" ;;
          esac
        done
        ;;
    esac
  else
    log_error "No flags given and not interactive. Use --tool=, --docker, --repo, or --all."
    exit 1
  fi
fi

# ── Check if anything selected ──
if [ "$REMOVE_OPENCODE" = false ] && [ "$REMOVE_CODEX" = false ] \
   && [ "$REMOVE_CLAUDE" = false ] && [ "$REMOVE_PI" = false ] \
   && [ "$REMOVE_DOCKER" = false ] && [ "$REMOVE_REPO" = false ]; then
  log_error "Nothing selected for uninstall."
  exit 1
fi

# ── Summary + confirmation ──
echo ""
log_step "Uninstall summary"
[ "$DRY_RUN" = true ] && log_dim "(dry-run — nothing will be deleted)"

# Remove lines from ~/.bashrc matching a pattern (or between marker pairs)
remove_bashrc_block() {
  local start_marker="$1" end_marker="${2:-}"
  local bashrc="$HOME/.bashrc"
  [ ! -f "$bashrc" ] && return 0
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would clean .bashrc: $start_marker"
    return 0
  fi
  local tmp
  tmp=$(mktemp)
  if [ -n "$end_marker" ]; then
    # Remove block between markers (inclusive)
    awk -v s="$start_marker" -v e="$end_marker" '
      $0 ~ s { skip=1; next }
      $0 ~ e { skip=0; next }
      !skip { print }
    ' "$bashrc" > "$tmp"
  else
    # Remove lines matching the pattern
    grep -v "$start_marker" "$bashrc" > "$tmp" || true
  fi
  { cat "$tmp" > "$bashrc" && rm "$tmp"; } || { rm -f "$tmp"; log_warn "Failed to update .bashrc"; }
}

# Remove a commented section from .bashrc (comment line + following lines until blank line)
remove_bashrc_section() {
  local comment_marker="$1"
  local bashrc="$HOME/.bashrc"
  [ ! -f "$bashrc" ] && return 0
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would clean .bashrc section: $comment_marker"
    return 0
  fi
  local tmp
  tmp=$(mktemp)
  awk -v m="$comment_marker" '
    $0 ~ m { skip=1; next }
    skip && /^$/ { skip=0; next }
    skip { next }
    { print }
  ' "$bashrc" > "$tmp"
  { cat "$tmp" > "$bashrc" && rm "$tmp"; } || { rm -f "$tmp"; log_warn "Failed to update .bashrc"; }
}

# Build summary list
SUMMARY=""
add_summary() {
  if [ -n "$SUMMARY" ]; then
    SUMMARY="$SUMMARY, $1"
  else
    SUMMARY="$1"
  fi
}
[ "$REMOVE_OPENCODE" = true ] && add_summary "opencode"
[ "$REMOVE_CODEX" = true ]    && add_summary "codex"
[ "$REMOVE_CLAUDE" = true ]   && add_summary "claude"
[ "$REMOVE_PI" = true ]       && add_summary "pi"
[ "$REMOVE_DOCKER" = true ]   && add_summary "Docker stack"
[ "$REMOVE_REPO" = true ]     && add_summary "repository"

log_info "Will remove: $SUMMARY"

if [ "$SKIP_CONFIRM" = false ] && [ "$DRY_RUN" = false ]; then
  if is_interactive; then
    echo ""
    if ! prompt_yesno "Proceed with uninstall?" n; then
      log_info "Aborted."
      exit 0
    fi
  else
    log_error "Not interactive. Use --yes to skip confirmation."
    exit 1
  fi
fi

echo ""

# ── Remove opencode ──
if [ "$REMOVE_OPENCODE" = true ]; then
  log_step "Removing opencode"
  remove_path "$HOME/.config/opencode/opencode.json" "config"
  remove_path "$HOME/.config/opencode/oh-my-opencode-slim.json" "slim plugin config"
  remove_path "$HOME/.config/opencode/.oh-my-opencode-slim" "slim plugin state"
  # v2 replaces tui.json with cli.json — remove both (legacy tui.json[c] may
  # still linger from a v1 install), plus the service state file.
  remove_path "$HOME/.config/opencode/cli.json" "CLI state"
  remove_path "$HOME/.config/opencode/service.json" "service state"
  remove_path "$HOME/.config/opencode/tui.json" "TUI state"
  remove_path "$HOME/.config/opencode/tui.jsonc" "TUI state"
  remove_glob "$HOME/.config/opencode/tui.json.bak*" "TUI state backup"
  remove_glob "$HOME/.config/opencode/cli.json.bak*" "CLI state backup"
  remove_path "$HOME/.config/opencode/package.json" "plugin manifest"
  remove_path "$HOME/.config/opencode/package-lock.json" "plugin lockfile"
  remove_glob "$HOME/.config/opencode/opencode.json.bak.*" "config backup"
  remove_glob "$HOME/.config/opencode/opencode.json.bak" "config backup"
  remove_glob "$HOME/.config/opencode/oh-my-opencode-slim.json.bak.*" "slim config backup"
  remove_glob "$HOME/.config/opencode/oh-my-opencode-slim.json.bak" "slim config backup"
  # v2 runtime footprint: cache (bin/, npm/), data (opencode.db, storage/,
  # repos/, log/) and local state dirs.
  remove_path "$HOME/.cache/opencode" "cache"
  # Session data (sessions, storage, the local DB): prompted like bun —
  # the other three tools preserve their session data on uninstall, and
  # silent deletion is data loss. --yes (SKIP_CONFIRM) or AUTO_YES removes
  # (full-uninstall intent); AUTO_YES alone never reaches here in
  # standalone runs (bootstrap exports it, uninstall doesn't set it).
  if [ -d "$HOME/.local/share/opencode" ]; then
    if [ "$DRY_RUN" = true ]; then
      log_dim "  Would prompt: Remove opencode session data at ~/.local/share/opencode? (kept by default)"
    elif [ "${SKIP_CONFIRM:-false}" = true ] || [ "${AUTO_YES:-false}" = true ]; then
      rm -rf "$HOME/.local/share/opencode"
      log_ok "Removed session data: $HOME/.local/share/opencode/"
    elif is_interactive && { echo ""; prompt_yesno "Remove opencode session data at ~/.local/share/opencode? (sessions + storage — kept by default)" n; }; then
      rm -rf "$HOME/.local/share/opencode" && log_ok "Removed session data: $HOME/.local/share/opencode/"
    else
      log_dim "Keeping session data: $HOME/.local/share/opencode/ (default — remove manually if wanted)"
    fi
  fi
  remove_path "$HOME/.local/state/opencode" "local state"
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would remove: $HOME/.opencode/ (binary)"
    log_dim "  Would remove: $HOME/.config/opencode/node_modules/ (plugin deps — prompted)"
  else
    [ -d "$HOME/.opencode" ] && rm -rf "$HOME/.opencode" && log_ok "Removed binary: $HOME/.opencode/"
    # Bun runtime: installed by the pipeline (03a prereq) for slim's bunx.
    # Prompted like node_modules — it may serve other bun projects.
    # (--yes/AUTO_YES proceeds: full-uninstall intent.)
    if [ -d "$HOME/.bun" ]; then
      if [ "${SKIP_CONFIRM:-false}" = true ] || [ "${AUTO_YES:-false}" = true ]; then
        rm -rf "$HOME/.bun"
        log_ok "Removed bun runtime: $HOME/.bun/"
      elif is_interactive && { echo ""; prompt_yesno "Remove bun runtime (~/.bun)? (installed for slim's bunx — may be used by other projects)" n; }; then
        rm -rf "$HOME/.bun" && log_ok "Removed bun runtime: $HOME/.bun/"
      else
        log_dim "Keeping bun runtime: $HOME/.bun/ (no other opencode component uses it)"
      fi
    fi
    if [ -d "$HOME/.config/opencode/node_modules" ]; then
      if [ "${SKIP_CONFIRM:-false}" = true ] || [ "${AUTO_YES:-false}" = true ]; then
        rm -rf "$HOME/.config/opencode/node_modules"
        log_ok "Removed plugin deps: $HOME/.config/opencode/node_modules/"
      elif is_interactive && { echo ""; prompt_yesno "Remove opencode plugin node_modules? (may be used by other opencode projects)" n; }; then
        rm -rf "$HOME/.config/opencode/node_modules" && log_ok "Removed plugin deps: $HOME/.config/opencode/node_modules/"
      else
        log_dim "Keeping plugin deps: $HOME/.config/opencode/node_modules/ (may be used by other opencode projects)"
      fi
    fi
    # Clean .bashrc entries
    remove_bashrc_section "^# opencode$"
    remove_bashrc_section "Enable opencode built-in websearch"
    remove_bashrc_section "Enable slim v3 background orchestration"
    remove_bashrc_block "^# >>> oh-my-opencode-slim" "^# <<< oh-my-opencode-slim"
    [ -f "$HOME/.bashrc" ] && log_ok "Cleaned .bashrc entries"
  fi
fi

# ── Remove codex ──
if [ "$REMOVE_CODEX" = true ]; then
  log_step "Removing Codex CLI"
  remove_path "$HOME/.codex/config.toml" "config"
  remove_path "$HOME/.codex/model_catalog.json" "model catalog"
  remove_path "$HOME/.codex/.env" "env file"
  remove_glob "$HOME/.codex/config.toml.bak.*" "config backup"
  remove_glob "$HOME/.codex/model_catalog.json.bak.*" "model catalog backup"
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would run: npm uninstall -g @openai/codex"
  else
    # npm uninstall (may fail if registry out of sync — don't let set -e exit)
    set +e
    if command -v npm &>/dev/null; then
      npm uninstall -g @openai/codex 2>&1 | while IFS= read -r line; do log_dim "  $line"; done
    fi
    set -e
    # Force-remove binary and node_modules regardless of npm result
    rm -f /usr/local/bin/codex /usr/bin/codex /bin/codex 2>/dev/null || true
    rm -rf /usr/local/lib/node_modules/@openai/codex 2>/dev/null || true
    rm -rf /usr/lib/node_modules/@openai/codex 2>/dev/null || true
    hash -r 2>/dev/null || true
    if command -v codex &>/dev/null; then
      log_warn "codex binary still present at $(command -v codex)"
    else
      log_ok "Removed codex binary"
    fi
  fi
fi

# ── Remove claude ──
if [ "$REMOVE_CLAUDE" = true ]; then
  log_step "Removing Claude Code CLI"
  remove_path "$HOME/.claude/settings.json" "settings"
  remove_path "$HOME/.claude.json" "global config"
  remove_glob "$HOME/.claude.json.bak.*" "claude global config backups"
  remove_glob "$HOME/.claude/settings.json.bak.*" "settings backup"
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would run: npm uninstall -g @anthropic-ai/claude-code"
  else
    set +e
    if command -v npm &>/dev/null; then
      npm uninstall -g @anthropic-ai/claude-code 2>&1 | while IFS= read -r line; do log_dim "  $line"; done
    fi
    set -e
    rm -f /usr/local/bin/claude /usr/bin/claude /bin/claude 2>/dev/null || true
    rm -rf /usr/local/lib/node_modules/@anthropic-ai/claude-code 2>/dev/null || true
    rm -rf /usr/lib/node_modules/@anthropic-ai/claude-code 2>/dev/null || true
    hash -r 2>/dev/null || true
    if command -v claude &>/dev/null; then
      log_warn "claude binary still present at $(command -v claude)"
    else
      log_ok "Removed claude binary"
    fi
  fi
fi

# ── Remove pi ──
if [ "$REMOVE_PI" = true ]; then
  log_step "Removing Pi agent"
  remove_path "$HOME/.pi/agent/models.json" "config"
  remove_glob "$HOME/.pi/agent/models.json.bak.*" "config backup"
  remove_glob "$HOME/.pi/agent/mcp.json.bak.*" "MCP config backups"
  remove_path "$HOME/.pi/agent/bin" "pi installer binaries"
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would run: npm uninstall -g @earendil-works/pi-coding-agent"
  else
    set +e
    if command -v npm &>/dev/null; then
      npm uninstall -g @earendil-works/pi-coding-agent 2>&1 | while IFS= read -r line; do log_dim "  $line"; done
    fi
    set -e
    rm -f /usr/local/bin/pi /usr/bin/pi /bin/pi 2>/dev/null || true
    rm -rf /usr/local/lib/node_modules/@earendil-works/pi-coding-agent 2>/dev/null || true
    rm -rf /usr/lib/node_modules/@earendil-works/pi-coding-agent 2>/dev/null || true
    hash -r 2>/dev/null || true
    if command -v pi &>/dev/null; then
      log_warn "pi binary still present at $(command -v pi)"
    else
      log_ok "Removed pi binary"
    fi
  fi
  # Clean the .bashrc PATH entry added by the pi.dev installer
  remove_bashrc_block ".pi/agent/bin"
  # Also remove pi-managed Node.js if present
  if [ "$DRY_RUN" != true ] && [ -d "$HOME/.local/share/pi-node" ]; then
    if [ "${SKIP_CONFIRM:-false}" = true ] || [ "${AUTO_YES:-false}" = true ]; then
      rm -rf "$HOME/.local/share/pi-node"
      log_ok "Removed pi-managed Node.js: $HOME/.local/share/pi-node/"
      remove_bashrc_block "pi-node"
    elif is_interactive && { echo ""; prompt_yesno "Remove pi-managed Node.js at ~/.local/share/pi-node? (may break other projects using it)" n; }; then
      rm -rf "$HOME/.local/share/pi-node"
      log_ok "Removed pi-managed Node.js: $HOME/.local/share/pi-node/"
      # Clean .bashrc entries for pi-node
      remove_bashrc_block "pi-node"
    else
      log_dim "Keeping pi-managed Node.js: $HOME/.local/share/pi-node/"
    fi
  fi
fi

# ── Remove companion skill from uninstalled agents only ──
# Scope: only the agents being removed. Don't strip the skill from
# agents that stay installed — they still need it.
_skill_removed=false
REMOVE_TOOLS=""
[ "$REMOVE_OPENCODE" = true ] && REMOVE_TOOLS="$REMOVE_TOOLS opencode"
[ "$REMOVE_CODEX" = true ]    && REMOVE_TOOLS="$REMOVE_TOOLS codex"
[ "$REMOVE_CLAUDE" = true ]   && REMOVE_TOOLS="$REMOVE_TOOLS claude"
[ "$REMOVE_PI" = true ]       && REMOVE_TOOLS="$REMOVE_TOOLS pi"
for _tool in $REMOVE_TOOLS; do
  if "skill_exists_$_tool" 2>/dev/null; then
    if [ "$DRY_RUN" = true ]; then
      log_dim "  Would remove companion skill from $_tool"
    else
      "skill_uninstall_$_tool" 2>/dev/null || true
      log_ok "Removed companion skill from $_tool"
    fi
    _skill_removed=true
  fi
  # Remove agent tool bundles for this tool (drawio MCP + skill, REA
  # registration + skill). Single-tool removal must NOT run the global
  # `rea uninstall` (it is global scope) — only the per-tool registration.
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would remove REA + drawio registrations/skills from $_tool"
  else
    "mcp_unregister_$_tool" drawio 2>/dev/null || true
    "mcp_unregister_$_tool" rea 2>/dev/null || true
    bundle_uninstall_one "$_tool" drawio 2>/dev/null || true
    bundle_uninstall_one "$_tool" reverse-engineer-anything 2>/dev/null || true
  fi
done
[ "$_skill_removed" = true ] && [ "$DRY_RUN" != true ] && log_dim "Companion skill removed from uninstalled agent(s)"
# The unregister pass above rewrote pi's mcp.json (backup-then-write),
# creating a fresh .bak.* — remove it again (mirrors the --bundles pass).
[ "$REMOVE_PI" = true ] && remove_glob "$HOME/.pi/agent/mcp.json.bak.*" "pi MCP config backups"

# ── Global agent-bundle cleanup (only when every agent is being removed) ──
# REA's own uninstaller is GLOBAL (no per-client scope), so it must not run for
# single-tool removal. When all agents go, tear down the shared bits too.
if [ "$REMOVE_OPENCODE" = true ] && [ "$REMOVE_CODEX" = true ] \
   && [ "$REMOVE_CLAUDE" = true ] && [ "$REMOVE_PI" = true ]; then
  log_step "Removing global agent bundles"
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would run: rea uninstall (global)"
    log_dim "  Would run: npm uninstall -g rea-agents @drawio/mcp"
    log_dim "  Would remove: ~/.agents/skills/reverse-engineer-anything (shared REA skill)"
  else
    if command -v rea &>/dev/null; then
      timeout 120 rea uninstall 2>/dev/null || log_warn "rea uninstall reported an issue (ignored)"
    fi
    if command -v npm &>/dev/null; then
      npm uninstall -g rea-agents @drawio/mcp 2>/dev/null || true
    fi
    # Belt-and-braces: rea uninstall normally covers this, but orphan if the
    # rea binary is already gone. remove_path no-ops when the path is absent.
    remove_path "$HOME/.agents/skills/reverse-engineer-anything" "shared REA skill"
    rmdir "$HOME/.agents/skills" 2>/dev/null || true
    log_ok "Removed global REA + drawio packages"
  fi
  # NodeSource Node installed for the bundles is intentionally left in place —
  # it is a shared runtime other tools may depend on.
  log_dim "NodeSource Node (if installed for bundles) is left in place (shared runtime)"
fi

# ── Remove Docker stack ──
if [ "$REMOVE_DOCKER" = true ]; then
  log_step "Removing Docker stack"
  if command -v docker &>/dev/null; then
    if [ "$DRY_RUN" = true ]; then
      log_dim "  Would run: docker compose down -v --rmi all"
    else
      log_warn "Removing all containers, volumes (data, metrics, keys), and images — this is irreversible"
      compose_file="$PROJECT_DIR/docker-compose.yml"
      if [ -f "$compose_file" ]; then
        set +e
        docker compose -f "$compose_file" down -v --rmi all 2>&1 | while IFS= read -r line; do
          log_dim "  $line"
        done
        set -e
        log_ok "docker compose down completed"
      else
        log_warn "docker-compose.yml not found at $compose_file"
      fi
      # Fallback: stop/remove any lingering containers from this project
      # (covers cases where compose project name differs or compose file was missing)
      lingering=""
      lingering=$(docker ps -a --filter "name=litellm_" --format '{{.Names}}' 2>/dev/null || true)
      if [ -n "$lingering" ]; then
        log_warn "Found lingering containers: $lingering"
        echo "$lingering" | while IFS= read -r c; do
          docker rm -f "$c" 2>/dev/null || true
        done
        log_ok "Lingering containers removed"
      fi
      # Wait for ports to be freed (docker proxy can lag behind container removal)
      for port in 4000 5432 9090 3000; do
        for _ in $(seq 1 10); do
          if ! command -v ss >/dev/null 2>&1 || ! ss -tlnp 2>/dev/null | grep -qE ":${port}\b"; then
            break
          fi
          sleep 1
        done
      done
      log_ok "Docker stack removed"
    fi
  else
    log_warn "docker not found — skipping Docker cleanup"
  fi
fi

# ── Remove repository ──
if [ "$REMOVE_REPO" = true ]; then
  log_step "Removing repository"
  if [ "$DRY_RUN" = true ]; then
    log_dim "  Would remove: $PROJECT_DIR"
  else
    # Remove lock first (we hold the flock, but rm is fine)
    rm -f "$PROJECT_DIR/.bootstrap.lock" 2>/dev/null || true
    # Self-delete: can't rm the cwd, so cd home first
    cd "$HOME"
    rm -rf "$PROJECT_DIR"
    log_ok "Repository removed: $PROJECT_DIR"
  fi
fi

# ── Done ──
echo ""
if [ "$DRY_RUN" = true ]; then
  log_info "Dry-run complete. Re-run without --dry-run to actually remove."
else
  log_ok "Uninstall complete."
  if [ "$REMOVE_REPO" = true ]; then
    log_dim "Repository deleted. To reinstall:"
    log_dim "  curl -fsSL https://raw.githubusercontent.com/wallacelw/oh-my-coding-maas-gateway/main/scripts/bootstrap.sh | bash"
  else
    log_dim "To reinstall configs: re-run bootstrap.sh"
  fi
fi
