#!/usr/bin/env bash
# prereqs.sh — Shared prerequisite installation helpers
#
# Source from any script:
#   source "$(dirname "${BASH_SOURCE[0]}")/helpers/prereqs.sh"
#
# Mode is controlled by $PREREQ_MODE:
#   prompt — ask y/n before installing (default; interactive)
#   auto   — install without prompting (CI / explicit override)
#
# When stdin is not a TTY (e.g. agent piping answers, CI), prompts are
# auto-confirmed so installation proceeds without blocking.
#
# All functions are idempotent: safe to call multiple times.

# Ensure logging helpers are available
if ! declare -F log_error >/dev/null 2>&1; then
  source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
fi

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

# Run with sudo if not root, directly if root
_prereq_sudo() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif ! command -v sudo &>/dev/null; then
    log_error "sudo is required when not running as root. Install it or run as root."
    return 1
  else
    sudo "$@"
  fi
}
export -f _prereq_sudo

# Run apt-get update once per process
declare -g _PREREQ_APT_UPDATED=false
_prereq_apt_update_once() {
  if [ "$_PREREQ_APT_UPDATED" = true ]; then
    return 0
  fi
  run_with_spinner "Updating package index" _prereq_sudo apt-get update -qq
  _PREREQ_APT_UPDATED=true
}

# Exit 1 with an install hint
_prereq_fail() {
  local name="$1"
  log_error "Required prerequisite '$name' is not available and could not be installed."
  log_dim "Install it manually or check your package manager."
  exit 1
}

# Prompt user y/n (only in prompt mode); returns 0 for yes, 1 for no.
# Non-interactive shells (piped stdin / CI) auto-confirm.
# Uses prompt_yesno from common.sh for reliable /dev/tty handling.
_prereq_prompt() {
  local question="$1"
  if [ "${PREREQ_MODE:-prompt}" = "auto" ]; then
    return 0
  fi
  # Non-interactive shell or AUTO_YES → auto-install
  if ! is_interactive || [ "${AUTO_YES:-false}" = true ]; then
    return 0
  fi
  prompt_yesno "$question" y
}

# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

# Ensure a command is on PATH; install via apt-get if missing.
#   prereq_ensure_apt <display_name> <command> <apt_package> <reason>
prereq_ensure_apt() {
  local display_name="$1"
  local cmd="$2"
  local pkg="$3"
  local reason="$4"

  if command -v "$cmd" &>/dev/null; then
    return 0
  fi

  log_info "$reason"
  if ! _prereq_prompt "  Install $display_name?"; then
    _prereq_fail "$display_name"
  fi

  _prereq_apt_update_once
  if ! run_with_spinner "Installing $display_name" _prereq_sudo apt-get install -y -qq "$pkg"; then
    _prereq_fail "$display_name"
  fi
  export _PREREQ_APT_UPDATED=true

  if ! command -v "$cmd" &>/dev/null; then
    _prereq_fail "$display_name"
  fi
  log_ok "$display_name installed"
}

# Ensure bun is available (special: needs PATH sourcing after install)
#   prereq_ensure_bun <reason>
prereq_ensure_bun() {
  local reason="$1"

  if command -v bun &>/dev/null; then
    return 0
  fi

  log_info "$reason"
  if ! _prereq_prompt "  Install bun?"; then
    _prereq_fail "bun"
  fi

  # bun installer (bun.sh/install) requires unzip to extract the binary
  if ! command -v unzip &>/dev/null; then
    prereq_ensure_apt "unzip" "unzip" "unzip" "unzip is required to install bun"
  fi

  if ! run_with_spinner "Installing bun" bash -c 'curl -fsSL --max-time 60 https://bun.sh/install | bash'; then
    _prereq_fail "bun"
  fi
  export BUN_INSTALL="${BUN_INSTALL:-$HOME/.bun}"
  export PATH="$BUN_INSTALL/bin:$PATH"

  if ! command -v bun &>/dev/null; then
    _prereq_fail "bun"
  fi
  log_ok "bun installed"
}

# Ensure node + npm are available
#   prereq_ensure_npm <reason>
prereq_ensure_npm() {
  local reason="$1"

  if command -v npm &>/dev/null && command -v node &>/dev/null; then
    return 0
  fi

  log_info "$reason"
  if ! _prereq_prompt "  Install Node.js + npm?"; then
    _prereq_fail "npm/node"
  fi

  _prereq_apt_update_once
  if ! run_with_spinner "Installing Node.js + npm" _prereq_sudo apt-get install -y -qq nodejs npm; then
    _prereq_fail "npm/node"
  fi

  if ! command -v npm &>/dev/null; then
    _prereq_fail "npm"
  fi
  log_ok "Node.js + npm installed"
}

# Shared npm-global install with writable-prefix-or-sudo. Used by 03b, 03c,
# 03d (with --ignore-scripts --min-release-age=0), and 04. Extra args after
# <package-spec> are passed through to npm.
#   npm_install_global <package-spec> [npm-install-flags...]
npm_install_global() {
  local spec="$1"; shift
  local prefix
  prefix=$(npm config get prefix 2>/dev/null || echo "")
  if [ -n "$prefix" ] && [ -w "$prefix/lib/node_modules" ] 2>/dev/null; then
    run_with_spinner "Installing $spec" run_filtered "npm" npm install -g "$spec" "$@"
  else
    log_info "  npm global prefix not writable — using sudo"
    run_with_spinner "Installing $spec" run_filtered "npm" sudo npm install -g "$spec" "$@"
  fi
}

# Best-effort start of the Docker daemon, called under a spinner by
# prereq_ensure_docker. Tries systemctl, then service, then a direct dockerd
# launch, verifying after each; prints the dockerd trace on failure (captured
# by the caller's spinner). Returns 0 once `docker info` succeeds, non-zero
# otherwise — the caller's final check turns that into _prereq_fail.
_prereq_start_docker_daemon() {
  # Try each method and VERIFY — systemctl exists on systemd-less systems
  # too (containers, WSL: PID 1 is not systemd) and fails there, so a
  # bare attempt is not enough: check the daemon after each and fall
  # through to the next method.
  local _dlog=""
  if command -v systemctl &>/dev/null && _prereq_sudo systemctl start docker 2>/dev/null; then
    # systemctl claims success — give a slow start a moment before
    # falling through (avoids a redundant service/dockerd attempt
    # racing it).
    local _s=0
    while ! docker info &>/dev/null && [ "$_s" -lt 6 ]; do sleep 2; _s=$((_s + 2)); done
  fi
  if ! docker info &>/dev/null && command -v service &>/dev/null; then
    _prereq_sudo service docker start 2>/dev/null || true
  fi
  if ! docker info &>/dev/null; then
    # Last resort: launch dockerd directly. nohup — the daemon must
    # survive the invoking shell (an init-less box has no service
    # manager to own it). Log to a temp file so a failed start leaves
    # a diagnosable trace instead of a generic error.
    _dlog=$(mktemp 2>/dev/null) || _dlog="/tmp/dockerd.$$.log"
    _prereq_sudo sh -c "nohup dockerd >'$_dlog' 2>&1 &"
  fi
  # Wait for the daemon to accept connections (up to ~30s)
  local _waited=0
  while ! docker info &>/dev/null; do
    [ "$_waited" -ge 30 ] && break
    sleep 2
    _waited=$((_waited + 2))
  done
  # Still down? Surface the dockerd trace if we launched it ourselves.
  if ! docker info &>/dev/null && [ -n "$_dlog" ] && [ -s "$_dlog" ]; then
    echo "  dockerd output (tail):"
    tail -5 "$_dlog" 2>/dev/null
  fi
  docker info &>/dev/null
}

# Ensure docker + compose plugin + daemon are running
#   prereq_ensure_docker <reason>
prereq_ensure_docker() {
  local reason="$1"

  # Install docker engine if missing
  if ! command -v docker &>/dev/null; then
    log_info "$reason"
    if ! _prereq_prompt "  Install Docker?"; then
      _prereq_fail "docker"
    fi
    if ! run_with_spinner "Installing Docker Engine" bash -c 'curl -fsSL --max-time 120 https://get.docker.com | _prereq_sudo sh'; then
      _prereq_fail "docker"
    fi
    # Refresh PATH — get.docker.com installs to /usr/bin which should exist
    hash -r 2>/dev/null || true
  fi

  # Verify docker is now available
  if ! command -v docker &>/dev/null; then
    _prereq_fail "docker"
  fi

  # Ensure compose plugin
  if ! docker compose version &>/dev/null; then
    log_info "Docker Compose plugin is needed to orchestrate multi-container stacks"
    _prereq_apt_update_once
    if ! run_with_spinner "Installing Docker Compose plugin" _prereq_sudo apt-get install -y -qq docker-compose-v2; then
      _prereq_fail "docker-compose-v2"
    fi
  fi

  # Start daemon if not running
  if ! docker info &>/dev/null; then
    # The whole wait (systemctl/service/dockerd attempts + the up-to-30s
    # verification loop) runs under one spinner; its failure output (the
    # dockerd trace) is dumped by the spinner. The final check below turns a
    # still-down daemon into _prereq_fail.
    run_with_spinner "Starting Docker daemon" _prereq_start_docker_daemon || true
  fi

  # Final check
  if ! docker info &>/dev/null; then
    _prereq_fail "docker daemon"
  fi
  log_ok "Docker ready"
}

# Returns 0 when $1's realpath resolves inside a pi-managed tree. Pi bundles its
# own versioned Node under ~/.local/share/pi-node (swapped wholesale on pi
# install/update) and owns ~/.pi. Registering MCP bundles with absolute paths
# inside those dirs breaks the moment pi swaps them; INSTALLATION.md documents
# that pi-managed Node never satisfies the Node ensure. The default
# ~/.local/share/pi-node is always checked; XDG_DATA_HOME/pi-node is also
# checked but only when it is an
# absolute path (a relative value can never match an absolute realpath). Empty/
# nonexistent candidates and readlink failures are treated as NOT pi-managed (the
# caller's _node_mcp_ver guard then rejects them cleanly).
#   _node_mcp_is_pi_managed <candidate>
_node_mcp_is_pi_managed() {
  local cand="$1" real pi_node_default pi_node_xdg="" pi_agent pat
  [ -n "$cand" ] || return 1
  real=$(readlink -f "$cand" 2>/dev/null) || return 1
  [ -n "$real" ] || return 1
  pi_node_default=$(readlink -f "$HOME/.local/share/pi-node" 2>/dev/null || echo "$HOME/.local/share/pi-node")
  # pi's installer honors XDG_DATA_HOME; honor it here only when absolute so a
  # relative value cannot silently disable the exclusion.
  if [ -n "${XDG_DATA_HOME:-}" ]; then
    case "${XDG_DATA_HOME}" in
      /*) pi_node_xdg=$(readlink -f "${XDG_DATA_HOME}/pi-node" 2>/dev/null || echo "${XDG_DATA_HOME}/pi-node") ;;
    esac
  fi
  pi_agent=$(readlink -f "$HOME/.pi" 2>/dev/null || echo "$HOME/.pi")
  for pat in "$pi_node_default" "$pi_node_xdg" "$pi_agent"; do
    [ -n "$pat" ] || continue
    case "$real" in
      "$pat"/*) return 0 ;;
    esac
  done
  return 1
}

# ---------------------------------------------------------------------------
# Node for the agent tool bundles — SOFT-FAIL contract
# ---------------------------------------------------------------------------
# Ensures a Node.js >= NODE_MCP_MIN_VERSION is available for the optional
# REA + drawio MCP bundles. Unlike the prereq_ensure_* helpers above, this one
# NEVER calls _prereq_fail/exit: it returns 1 when it cannot satisfy the
# requirement so the caller can warn and skip the bundles (the companion skill
# still runs). It installs NodeSource Node 22.x when needed.
#
# On success it sets and exports NODE_MCP_BIN_DIR to the directory holding the
# resolved node binary, so callers can `export PATH="$NODE_MCP_BIN_DIR:$PATH"`
# (the pi-managed node, which is too old, shadows PATH otherwise).
#
#   prereq_ensure_node_mcp [reason]
prereq_ensure_node_mcp() {
  local reason="${1:-Node.js is required for the agent tool bundles}"
  local min="${NODE_MCP_MIN_VERSION:-22.23.4}"
  local cand ver

  # Resolve a node binary that meets the floor. Prefer the system node
  # (/usr/bin, /usr/local/bin) over the pi-managed one on PATH, which may be
  # too old. `command -v node` is checked last so a too-old PATH node does not
  # mask a good system node.
  # Echoes the version (for capture) when it qualifies; does NOT set globals
  # itself (that must happen in this function, not in a command-substitution
  # subshell).
  _node_mcp_ver() {
    local bin="$1" v
    [ -n "$bin" ] && [ -x "$bin" ] || return 1
    v=$("$bin" -v 2>/dev/null | sed 's/^v//' | tr -d '[:space:]')
    [ -n "$v" ] || return 1
    if version_ge "$v" "$min"; then echo "$v"; return 0; fi
    return 1
  }

  for cand in /usr/bin/node /usr/local/bin/node "$(command -v node 2>/dev/null || true)"; do
    if _node_mcp_is_pi_managed "$cand"; then continue; fi
    if ver=$(_node_mcp_ver "$cand"); then
      NODE_MCP_BIN_DIR="$(cd "$(dirname "$cand")" && pwd)"
      export NODE_MCP_BIN_DIR
      log_ok "Node.js v$ver >= $min at $NODE_MCP_BIN_DIR/node"
      _prereq_ensure_ps
      return 0
    fi
  done

  # Not satisfied — offer to install NodeSource Node 22.x.
  log_info "$reason (need Node >= $min)"
  if ! _prereq_prompt "  Install Node.js 22.x from NodeSource?"; then
    log_warn "Node.js >= $min not available"
    return 1
  fi

  _prereq_apt_update_once
  _prereq_sudo apt-get install -y -qq ca-certificates curl gnupg >/dev/null 2>&1 || true

  local ns_tmp
  ns_tmp=$(mktemp /tmp/nodesource_setup.XXXXXX.sh 2>/dev/null || echo "/tmp/nodesource_setup.$$.sh")
  if ! curl -fsSL --max-time 120 "https://deb.nodesource.com/setup_22.x" -o "$ns_tmp" 2>/dev/null; then
    log_warn "Failed to download the NodeSource setup script"
    rm -f "$ns_tmp"
    return 1
  fi
  if ! run_with_spinner "Configuring NodeSource Node 22.x" _prereq_sudo bash "$ns_tmp"; then
    log_warn "NodeSource repository setup failed"
    rm -f "$ns_tmp"
    return 1
  fi
  rm -f "$ns_tmp"
  if ! run_with_spinner "Installing Node.js 22.x" _prereq_sudo apt-get install -y -qq nodejs; then
    log_warn "Node.js installation failed"
    return 1
  fi
  hash -r 2>/dev/null || true

  # Re-verify (once) — never loop.
  for cand in /usr/bin/node /usr/local/bin/node "$(command -v node 2>/dev/null || true)"; do
    if _node_mcp_is_pi_managed "$cand"; then continue; fi
    if ver=$(_node_mcp_ver "$cand"); then
      NODE_MCP_BIN_DIR="$(cd "$(dirname "$cand")" && pwd)"
      export NODE_MCP_BIN_DIR
      log_ok "Node.js v$ver installed at $NODE_MCP_BIN_DIR/node"
      _prereq_ensure_ps
      return 0
    fi
  done

  log_warn "Node.js >= $min not available"
  return 1
}

# Verify procps `ps` exists (REA diagnostics need it). Soft-fail: attempt an
# apt install if missing, otherwise just warn — never exits.
_prereq_ensure_ps() {
  if command -v ps &>/dev/null; then
    return 0
  fi
  log_info "procps (ps) is needed for agent bundle diagnostics"
  if _prereq_prompt "  Install procps?"; then
    _prereq_apt_update_once
    _prereq_sudo apt-get install -y -qq procps >/dev/null 2>&1 || true
  fi
  if command -v ps &>/dev/null; then
    log_ok "procps installed"
    return 0
  fi
  log_warn "procps 'ps' is unavailable — some diagnostics may not run"
  return 0
}
