#!/usr/bin/env bash
# common.sh — Shared utility helpers
#
# Source from any script:
#   source "$(dirname "${BASH_SOURCE[0]}")/helpers/common.sh"
#
# Provides:
#   source_env <project_dir>   — load .env into the environment (no-op if absent)
#   retry_curl curl_args...  — retry curl with backoff (3 attempts)
#   strip_jsonc <file>         — strip // and /* */ comments outside strings
#   mask_key <key>             — print first8...last4 of a key
#   file_perms <file>          — print numeric perms (Linux stat -c / BSD stat -f)
#   backup_with_prune <file> [keep] — backup to <file>.bak.<timestamp>, prune to newest N (default 3)
#   version_compare <a> <b>    — 0 if equal, 1 if a<b, 2 if a>b (numeric per-component)
#   version_ge <a> <b>         — returns 0 when a >= b (strips leading 'v')
#
#   ── Logging (colored, action-labeled) ──
#   log_step "title"           — bold green box-drawing section header
#   log_ok "msg"               — green ✓
#   log_info "msg"             — blue →
#   log_warn "msg"             — yellow ⚠ (stderr)
#   log_error "msg"            — red ✗ (stderr)
#   log_dim "msg"              — dim secondary text
#   log_desc "msg"             — cyan ℹ description text
#   log_done "msg"             — green ✓ with dim text (completion line)
#
#   ── Prompts (interactive, auto-default on non-TTY) ──
#   prompt_yesno "question" [y|n]  — returns 0 (yes) or 1 (no)
#   prompt_input "question" [default]  — echoes user input or default
#   prompt_password "question" [default]  — echoes password (no echo, or default)
#
#   ── Subprocess output filtering ──
#   run_filtered "tag" cmd...  — run cmd, filter noise, prefix lines with [tag]

# ── Color setup ──────────────────────────────────────────────
if [ -t 1 ]; then
  C_RESET="\033[0m"  C_BOLD="\033[1m"  C_DIM="\033[2m"
  C_RED="\033[31m"   C_GREEN="\033[32m" C_YELLOW="\033[33m"
  C_BLUE="\033[34m"  C_CYAN="\033[36m"
else
  C_RESET="" C_BOLD="" C_DIM=""
  C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_CYAN=""
fi

# Load .env (if present) into the environment so scripts are self-sufficient.
# Usage: source_env "$PROJECT_DIR"
source_env() {
  local project_dir="$1"
  if [ -f "$project_dir/.env" ]; then
    # shellcheck source=/dev/null
    set -a; source "$project_dir/.env"; set +a
  fi
}

# Retry curl with backoff (3 attempts, 2s/4s delays).
# Usage: retry_curl curl_args...
# With `--config -`, stdin (the config heredoc) is buffered once and
# re-fed on each attempt — the first curl consumes the heredoc, and
# retries would otherwise send the request without the config headers.
retry_curl() {
  local max_attempts=3 delay=2 attempt=1 err=""
  local cfg="" feed_stdin=false prev="" arg
  for arg in "$@"; do
    if [ "$prev" = "--config" ] && [ "$arg" = "-" ]; then
      cfg=$(cat)
      feed_stdin=true
      break
    fi
    prev="$arg"
  done
  while [ $attempt -le $max_attempts ]; do
    if [ "$feed_stdin" = true ]; then
      err=$(printf '%s' "$cfg" | curl "$@" 2>&1) && return 0
    else
      err=$(curl "$@" 2>&1) && return 0
    fi
    [ $attempt -lt $max_attempts ] && sleep $delay
    attempt=$((attempt + 1))
  done
  [ -n "$err" ] && echo "  curl error: $err" >&2
  return 1
}

# Strip JSONC comments (// and /* */) outside of quoted strings.
# Usage: strip_jsonc <file>   (prints cleaned JSON to stdout)
strip_jsonc() {
  python3 -c "
import sys
text = sys.stdin.read()
result = []
in_string = False
escape = False
i = 0
while i < len(text):
    c = text[i]
    if escape:
        result.append(c)
        escape = False
        i += 1
        continue
    if in_string:
        result.append(c)
        if c == '\\\\':
            escape = True
        elif c == '\"':
            in_string = False
        i += 1
        continue
    if c == '\"':
        in_string = True
        result.append(c)
        i += 1
        continue
    if c == '/' and i + 1 < len(text):
        if text[i+1] == '/':
            while i < len(text) and text[i] != '\\n':
                i += 1
            continue
        elif text[i+1] == '*':
            i += 2
            while i + 1 < len(text) and not (text[i] == '*' and text[i+1] == '/'):
                i += 1
            if i + 1 >= len(text):
                break
            i += 2
            continue
    result.append(c)
    i += 1
sys.stdout.write(''.join(result))
" < "$1" 2>/dev/null || cat "$1"
}

# Print a masked form of a key: first8...last4 (short keys are never
# revealed in full).
# Usage: mask_key "sk-abcdef..."
mask_key() {
  local key="$1"
  if [ -z "$key" ]; then
    echo ""
  elif [ ${#key} -ge 12 ]; then
    echo "${key:0:8}...${key: -4}"
  elif [ ${#key} -ge 8 ]; then
    echo "${key:0:4}...${key: -2}"
  else
    echo "****"
  fi
}

# ── Version comparison ──────────────────────────────────────
# Compare dotted versions numerically (a leading 'v' is ignored).
# Returns 0 if equal, 1 if v1 < v2, 2 if v1 > v2.
# Usage: version_compare "1.2.0" "1.2.1"
version_compare() {
  local v1="${1#v}" v2="${2#v}"
  if [ "$v1" = "$v2" ]; then return 0; fi
  local IFS=.
  local i a1 a2 n1 n2
  read -ra a1 <<< "$v1"
  read -ra a2 <<< "$v2"
  for ((i = 0; i < ${#a1[@]} || i < ${#a2[@]}; i++)); do
    n1=${a1[i]:-0} n2=${a2[i]:-0}
    # Guard against non-numeric components (e.g. "1.2.0-rc1")
    [[ "$n1" =~ ^[0-9]+$ ]] || n1=0
    [[ "$n2" =~ ^[0-9]+$ ]] || n2=0
    if (( n1 < n2 )); then return 1; fi
    if (( n1 > n2 )); then return 2; fi
  done
  return 0
}

# True when $1 >= $2 (both stripped of a leading 'v'). Returns 0/1.
# Usage: if version_ge "$(node -v)" "22.23.4"; then ...
version_ge() {
  local rc=0
  version_compare "$1" "$2" || rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]
}

# Get file permissions (Linux stat -c or BSD stat -f). Prints the numeric
# mode (e.g. 600); empty when the file is missing or stat fails.
# Usage: file_perms <file>
file_perms() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1" 2>/dev/null; }

# Backup <file> to <file>.bak.<timestamp>, keeping only the newest N (default 3).
# Prints the backup path. No-op (returns 0) if the file doesn't exist.
# Usage: backup_with_prune <file> [keep=3]
backup_with_prune() {
  local file="$1" keep="${2:-3}"
  [ -f "$file" ] || return 0
  local backup="$file.bak.$(date +%Y%m%d%H%M%S)"
  cp "$file" "$backup"
  # Prune oldest backups beyond keep count (glob loop — safe with spaces)
  local old; local backups=()
  for old in "$file".bak.*; do [ -e "$old" ] && backups+=("$old"); done
  local i
  for ((i = 0; i < ${#backups[@]} - keep; i++)); do rm -f -- "${backups[i]}" 2>/dev/null || true; done
  echo "$backup"
}

# ── Logging functions ────────────────────────────────────────

log_step() {
  local text="$*"
  local width=${#text}
  local border=""
  local i
  for ((i = 0; i < width + 4; i++)); do border+="─"; done
  echo ""
  echo -e "${C_BOLD}${C_GREEN}┌${border}┐${C_RESET}"
  echo -e "${C_BOLD}${C_GREEN}│  ${text}  │${C_RESET}"
  echo -e "${C_BOLD}${C_GREEN}└${border}┘${C_RESET}"
}

log_ok() {
  echo -e "  ${C_GREEN}✓${C_RESET} $*"
}

log_info() {
  echo -e "  ${C_BLUE}→${C_RESET} $*"
}

log_warn() {
  echo -e "  ${C_YELLOW}⚠${C_RESET} $*" >&2
}

log_error() {
  echo -e "  ${C_RED}✗${C_RESET} $*" >&2
}

log_desc() {
  echo -e "  ${C_CYAN}ℹ${C_RESET} ${C_CYAN}$*${C_RESET}"
}

log_done() {
  echo -e "  ${C_GREEN}✓${C_RESET} ${C_DIM}$*${C_RESET}"
}

log_dim() {
  echo -e "  ${C_DIM}$*${C_RESET}"
}

# ── Prompt functions ─────────────────────────────────────────
# All prompts read from /dev/tty (not stdin) so they work under
# `curl | bash` where stdin is the curl pipe. is_interactive checks
# for a controlling terminal rather than stdin being a TTY.

# Returns 0 if a controlling terminal is available (/dev/tty is a char device
# AND can be opened — on headless hosts (cron, CI, no controlling terminal)
# the device node exists but opening it fails with ENXIO, which must count
# as non-interactive or every prompt leaks an error and falls back anyway).
# Usage: if is_interactive; then ...
is_interactive() {
  [ -c /dev/tty ] || return 1
  ( exec 3</dev/tty ) 2>/dev/null
}

# Yes/no prompt. Returns 0 for yes, 1 for no.
# Usage: prompt_yesno "Use auto-generated value?" y
prompt_yesno() {
  local question="$1" default="${2:-y}"
  local hint
  if [ "$default" = "y" ]; then hint="[Y/n]"; else hint="[y/N]"; fi
  if ! is_interactive; then
    [ "$default" = "y" ] && return 0 || return 1
  fi
  echo -ne "  ${C_BOLD}${C_CYAN}?${C_RESET} ${C_BOLD}$question${C_RESET} ${C_DIM}$hint${C_RESET} " >&2
  local answer
  read -r answer < /dev/tty
  case "${answer:-}" in
    [Yy]*) return 0 ;;
    [Nn]*) return 1 ;;
    *) [ "$default" = "y" ] && return 0 || return 1 ;;
  esac
}

# Text input prompt with optional default. Echoes the result.
# Usage: prompt_input "Install directory" "/home"
prompt_input() {
  local question="$1" default="${2:-}"
  local hint=""
  [ -n "$default" ] && hint=" ${C_DIM}(default: $default)${C_RESET}"
  if ! is_interactive; then
    echo "$default"; return
  fi
  echo -ne "  ${C_BOLD}${C_CYAN}?${C_RESET} ${C_BOLD}$question${C_RESET}$hint: " >&2
  local answer
  read -r answer < /dev/tty
  echo "${answer:-$default}"
}

# Password prompt with optional auto-generated default.
# If default is provided and TTY: offers to use it or enter custom.
# If non-TTY: echoes the default.
# Usage: prompt_password "DB_PASSWORD" "$auto_generated_value" [prefix]
# When prefix is given, custom input must start with it (re-prompts on mismatch).
# Custom input cannot be empty (re-prompts).
prompt_password() {
  local label="$1" default="$2" prefix="${3:-}"
  if ! is_interactive; then
    echo "$default"; return
  fi
  echo -e "  ${C_BOLD}${C_CYAN}?${C_RESET} ${C_BOLD}$label${C_RESET}" >&2
  echo -e "    ${C_DIM}Auto-generated: $(mask_key "$default")${C_RESET}" >&2
  if prompt_yesno "Use auto-generated value?" y; then
    echo "$default"
    return
  fi
  while true; do
    if [ -n "$prefix" ]; then
      echo -ne "  ${C_BOLD}Enter custom value${C_RESET} ${C_DIM}(must start with '$prefix')${C_RESET}: " >&2
    else
      echo -ne "  ${C_BOLD}Enter custom value${C_RESET}: " >&2
    fi
    local answer
    read -r answer < /dev/tty
    if [ -z "$answer" ]; then
      log_dim "Value cannot be empty. Please try again."
      continue
    fi
    if [ -n "$prefix" ] && [ "${answer#$prefix}" = "$answer" ]; then
      log_warn "Value must start with '$prefix'. Please try again."
      continue
    fi
    echo "$answer"
    return
  done
}

# ── Subprocess output filtering ──────────────────────────────
# Run a command, capture output, filter known noise (star prompts,
# npm warnings, blank lines), and display remaining lines with a
# dim [tag] prefix. Returns the command's exit code.
# Usage: run_filtered "slim" bunx oh-my-opencode-slim@<version> install --no-tui
run_filtered() {
  local tag="$1"; shift
  local rc output line
  output=$("$@" 2>&1 </dev/null) && rc=0 || rc=$?
  while IFS= read -r line; do
    case "$line" in
      *"star"*|*"Star"*|*"⭐"*|*"github.com/"*"star"*) continue ;;
      *"npm warn"*|*"npm WARN"*|*"npm notice"*) continue ;;
      *"warning:"*"deprecated"*) continue ;;
      "") continue ;;
    esac
    echo -e "  ${C_DIM}[$tag] $line${C_RESET}"
  done <<< "$output"
  return $rc
}

# ── Spinner for long-running operations ───────────────────────
# Runs a command in the background with a dim spinner.
# Output is captured to a temp file and shown on failure.
# Usage: run_with_spinner "Installing Docker" command args...
run_with_spinner() {
  local msg="$1"; shift
  local spin='|/-\'
  local i=0 pid rc
  local tmpfile
  # No predictable-path fallback: on a multiuser box a pre-created
  # /tmp/.spinner.$$ (sticky-bit /tmp) breaks the redirect anyway —
  # fail loudly instead of writing to a guessable path.
  tmpfile=$(mktemp) || return 1
  printf "  ${C_DIM}%s... ${C_RESET}" "$msg" >&2
  "$@" &>"$tmpfile" &
  pid=$!
  while kill -0 $pid 2>/dev/null; do
    # Elapsed seconds: a multi-minute step (image pulls, npm installs)
    # must look alive, not stuck — the ticking clock is the indicator.
    printf "\r  ${C_DIM}%s... %s [%ds]${C_RESET}" "$msg" "${spin:i%4:1}" "$((i * 3 / 10))" >&2
    sleep 0.3
    i=$((i + 1))
  done
  wait $pid && rc=0 || rc=$?
  # The completion lines carry the elapsed ("done [42s]") — the step's
  # duration is the last useful thing to say, and the longer line also
  # fully overwrites the final spinner frame (a bare "done" left the
  # frame's tail behind: "dones]").
  if [ $rc -eq 0 ]; then
    printf "\r  ${C_DIM}%s... ${C_GREEN}done${C_RESET} ${C_DIM}[%ds]${C_RESET}\n" "$msg" "$((i * 3 / 10))" >&2
  else
    printf "\r  ${C_DIM}%s... ${C_RED}failed${C_RESET} ${C_DIM}[%ds]${C_RESET}\n" "$msg" "$((i * 3 / 10))" >&2
    # Show captured output on failure for debugging
    if [ -s "$tmpfile" ]; then
      echo -e "  ${C_DIM}--- output ---${C_RESET}" >&2
      tail -20 "$tmpfile" | while IFS= read -r line; do
        echo -e "  ${C_DIM}  $line${C_RESET}" >&2
      done
    fi
  fi
  rm -f "$tmpfile" 2>/dev/null || true
  return $rc
}
