#!/usr/bin/env bash
# helpers/versions.sh — Component version display helpers
#
# Provides:
#   show_installed_versions <project_dir>
#     Print installed/pinned versions of every component as an aligned
#     table (coding tools from PATH, slim plugin + Docker image tags
#     from repo files):
#       project, opencode, oh-my-opencode-slim, codex, claude-code, pi,
#       litellm, postgresql, prometheus, grafana
#
# Sourced by: bootstrap.sh, 02_litellm.sh, 03a_opencode.sh, 03d_pi.sh,
# 04_skills_mcps.sh, 05_validate.sh, update.sh
# (helpers/common.sh must be sourced first —
# C_BOLD/C_DIM/C_RESET colors come from there).
#
# Every version fetch is failure-safe (2>/dev/null + || fallbacks):
# a missing tool or file yields an empty value, printed as a dim
# "(not installed)" — never a set -e trap.

# ── Versions manifest ────────────────────────────────────────
# This file is the stack's single versions manifest: every pin that has no
# native home lives here. Docker image tags are compose-native and stay in
# docker-compose.yml (compose_image_tag parses them) — the compose pin is
# the homologated target update.sh applies (pull + up). The coding tools
# are homologated below: the 03x installers install THESE exact versions
# and update.sh brings a drifted live install back to them — never to
# upstream latest. A component only moves through its own review
# (changelog check → validation), which bumps the entry here; update.sh
# is the sole applier.

# Agent tool bundle pins — the additional bundles (REA, drawio) installed
# on demand by scripts/04_skills_mcps.sh (lean-all: not default) and
# checked by scripts/05_validate.sh. rea-agents 6.10.x
# `rea setup --client opencode` writes the v2 `mcp.servers` config shape
# that opencode v2 reads (see helpers/mcp.sh).
REA_AGENTS_VERSION="6.10.1"
DRAWIO_MCP_VERSION="1.13.1"
# REA (rea-agents) requires Node >= 22.23.4; the drawio stdio server runs on
# the same resolved node. Both bundles share this floor.
NODE_MCP_MIN_VERSION="22.23.4"

# ── opencode + slim pins ─────────────────────────────────────
# The slim plugin pin — substituted into the installer command and the
# template $schema URL by 03a; a slim review bumps it here.
SLIM_VERSION="3.0.10"
# The opencode binary floor — slim's engines.opencode; bump together
# with SLIM_VERSION.
OPENCODE_MIN_VERSION="2.6.0"

# ── Homologated coding-tool versions ─────────────────────────
# The reviewed stack: the 03x installers install these exact versions
# (opencode's installer via --version, npm via @<version>) and update.sh
# homologates a drifted live install to them. pi's dev-managed installer
# and self-updater deliver upstream latest — the one component where the
# pin cannot be enforced by tooling (npm installs honor it).
OPENCODE_VERSION="2.6.7"
CODEX_VERSION="0.180.0"
CLAUDE_CODE_VERSION="2.1.357"
PI_VERSION="1.11.0"

# ── Repo file pin getters ────────────────────────────────────
# Single-source-of-truth readers shared by show_installed_versions and by
# 02_litellm.sh / 05_validate.sh / update.sh, so each pin is parsed in exactly
# one place.

# slim_version [project_dir]
#   Print the SLIM_VERSION pin from this file (the versions manifest).
#   The project_dir argument is retained for call-site compatibility.
slim_version() {
  echo "${SLIM_VERSION:-}"
}

# compose_image_tag <service> [compose_file]
#   Print the image tag pinned in docker-compose.yml for one of
#   litellm|postgres|prometheus|grafana, exactly as written (leading "v"
#   preserved — e.g. v1.115.0, 16.16-alpine3.25, v3.17.0, 13.4.1).
compose_image_tag() {
  local svc="$1" compose_file="${2:-${PROJECT_DIR:-.}/docker-compose.yml}"
  case "$svc" in
    litellm)    grep 'image:.*litellm:' "$compose_file" 2>/dev/null | head -1 | sed 's/.*litellm://' || true ;;
    postgres)   grep 'image:.*postgres:' "$compose_file" 2>/dev/null | head -1 | sed 's/.*postgres://' || true ;;
    prometheus) grep 'image:.*prom/prometheus:' "$compose_file" 2>/dev/null | head -1 | sed 's/.*prom\/prometheus://' || true ;;
    grafana)    grep 'image:.*grafana/grafana:' "$compose_file" 2>/dev/null | head -1 | sed 's|.*grafana/grafana:||' || true ;;
    *)          return 1 ;;
  esac
}

# rea_reported_version
#   Print the version rea-agents actually reports, launched the way its MCP
#   registrations launch it: through an explicit node binary, never via the
#   `rea` shebang. The shebang re-resolves node from PATH, which the too-old
#   pi-managed node shadows in fresh shells — rea then fails to run and the
#   version reads as '' (the H2 validation failure), even though every agent
#   still works (rea setup pins the node into each registration). Candidate
#   order matches prereq_ensure_node_mcp (system node first, pi-managed
#   skipped, floor >= NODE_MCP_MIN_VERSION) — the same node rea setup ran
#   under, i.e. the one the registrations pin. Falls back to plain
#   `rea --version` when no node meets the floor. Empty output = rea not
#   runnable (not installed, or no usable node).
rea_reported_version() {
  local rea_bin cand ver node_bin=""
  rea_bin=$(command -v rea 2>/dev/null || true)
  [ -n "$rea_bin" ] || return 0
  for cand in /usr/bin/node /usr/local/bin/node "$(command -v node 2>/dev/null || true)"; do
    [ -n "$cand" ] && [ -x "$cand" ] || continue
    # Simplified pi-managed skip (prereqs' _node_mcp_is_pi_managed also
    # excludes ~/.pi and honors XDG; update.sh does not source prereqs.sh,
    # so the full check cannot be shared — the floor check below remains
    # the real guard either way).
    case "$(readlink -f "$cand" 2>/dev/null || echo "$cand")" in
      */pi-node/*) continue ;;
    esac
    ver=$("$cand" --version 2>/dev/null | sed 's/^v//' | tr -d '[:space:]' || true)
    [ -n "$ver" ] && version_ge "$ver" "${NODE_MCP_MIN_VERSION:-22.23.4}" || continue
    node_bin="$cand"
    break
  done
  if [ -n "$node_bin" ]; then
    "$node_bin" "$rea_bin" --version 2>/dev/null | sed 's/^v//' | tr -d '[:space:]' || true
  else
    rea --version 2>/dev/null | sed 's/^v//' | tr -d '[:space:]' || true
  fi
}

# ── Print one aligned table row ──
# Empty value → dim "(not installed)".
# Usage: _version_row "label" "value"
_version_row() {
  local label="$1" value="$2"
  if [ -z "$value" ]; then
    value="${C_DIM}(not installed)${C_RESET}"
  fi
  printf "    ${C_DIM}%-22s${C_RESET} %s\n" "$label" "$value"
}

# Print installed/pinned versions of every component as an aligned table.
# Usage: show_installed_versions "$PROJECT_DIR"
show_installed_versions() {
  local project_dir="$1"
  local compose_file="$project_dir/docker-compose.yml"
  local v_project v_opencode v_slim v_codex v_claude v_pi
  local v_litellm v_postgres v_prometheus v_grafana

  # project — first line of VERSION, shown in the v-prefixed form (v1.22.0)
  v_project=$(head -1 "$project_dir/VERSION" 2>/dev/null || true)
  if [ -n "$v_project" ]; then
    v_project="v${v_project#v}"
  fi

  # Coding tools (CLI on PATH)
  v_opencode=$(opencode --version 2>/dev/null || echo "")
  v_codex=$(codex --version 2>/dev/null | sed 's/codex-cli //' || echo "")
  v_claude=$(claude --version 2>/dev/null | sed 's/ (Claude Code)//' || echo "")
  v_pi=$(pi --version 2>/dev/null || echo "")

  # oh-my-opencode-slim — pinned in this file (SLIM_VERSION, the manifest)
  v_slim=$(slim_version "$project_dir")

  # Docker image tags pinned in docker-compose.yml
  v_litellm=$(compose_image_tag litellm "$compose_file")
  v_postgres=$(compose_image_tag postgres "$compose_file")
  v_prometheus=$(compose_image_tag prometheus "$compose_file")
  v_grafana=$(compose_image_tag grafana "$compose_file")

  # PostgreSQL tag is pinned (never floating) — annotate it
  if [ -n "$v_postgres" ]; then
    v_postgres="$v_postgres ${C_DIM}(pinned)${C_RESET}"
  fi

  echo ""
  echo -e "  ${C_BOLD}Component versions:${C_RESET}"
  _version_row "project"              "$v_project"
  _version_row "opencode"             "$v_opencode"
  _version_row "oh-my-opencode-slim"  "$v_slim"
  _version_row "codex"                "$v_codex"
  _version_row "claude-code"          "$v_claude"
  _version_row "pi"                   "$v_pi"
  _version_row "litellm"              "$v_litellm"
  _version_row "postgresql"           "$v_postgres"
  _version_row "prometheus"           "$v_prometheus"
  _version_row "grafana"              "$v_grafana"
}
