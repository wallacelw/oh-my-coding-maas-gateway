#!/usr/bin/env bash
# testing/sandbox-lifecycle.sh — the DinD sandbox lifecycle
#
# The full install → upgrade → uninstall flow in an isolated Docker
# container (no port clashes with the live stack, no risk to live
# configs). Exercises exactly the flows that cannot run against a
# live box: a fresh install of one release, the upgrade to another
# over it, and the full teardown.
#
# See testing/README.md for the pattern's rationale and the best
# practices this script embodies.
#
# Usage:
#   ./testing/sandbox-lifecycle.sh                          # main → the current branch, all tools
#   ./testing/sandbox-lifecycle.sh --from=origin/main --to=origin/opencode-v2
#   ./testing/sandbox-lifecycle.sh --tools=litellm           # the scoped (faster) lifecycle
#   ./testing/sandbox-lifecycle.sh --keep                    # keep the sandbox up after U2 (skip U3)
#
# Requirements: the local repo has a .env with HUAWEI_MAAS_API_KEY
# (the sandbox's smoke calls use it — masked in every captured line),
# ~8GB free disk, and Docker on the host.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

FROM_REF="origin/main"
TO_REF="$(git -C "$PROJECT_DIR" rev-parse --abbrev-ref --symbolic-full-name @{u} 2>/dev/null || echo HEAD)"
TOOLS="all"
KEEP=false
for arg in "$@"; do
  case "$arg" in
    --from=*)  FROM_REF="${arg#--from=}" ;;
    --to=*)    TO_REF="${arg#--to=}" ;;
    --tools=*) TOOLS="${arg#--tools=}" ;;
    --keep)    KEEP=true ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "Unknown flag: $arg (see --help)" >&2; exit 1 ;;
  esac
done
case "$TOOLS" in
  all|litellm) ;;
  *) echo "--tools must be 'all' or 'litellm'" >&2; exit 1 ;;
esac

LOG="/tmp/opencode/sandbox-lifecycle"
mkdir -p "$LOG"

# The real MaaS key (masked in every captured line)
KEY=$(sed -n 's/^HUAWEI_MAAS_API_KEY="*\([^"]*\).*/\1/p' "$PROJECT_DIR/.env" 2>/dev/null)
if [ -z "$KEY" ]; then
  echo "FATAL: no HUAWEI_MAAS_API_KEY in $PROJECT_DIR/.env — the sandbox needs it for its smoke calls" >&2
  exit 1
fi

step() { echo ""; echo "════════ $* ════════"; }

CID=$(docker run -d --privileged --cgroupns=host -v sandbox-lifecycle-docker:/var/lib/docker ubuntu:24.04 sleep infinity) || { echo "FATAL: container start failed" >&2; exit 1; }
echo "sandbox container: $CID"
trap 'docker rm -f "$CID" >/dev/null 2>&1 || true; docker volume rm sandbox-lifecycle-docker >/dev/null 2>&1 || true' EXIT
X()  { docker exec "$CID" bash -c "$*"; }
XC() { docker exec "$CID" bash -c "$* 2>&1"; }   # stderr captured INTO the log (log_* goes to stderr)

step "S0: base prerequisites (git + curl — the standalone entry requirements)"
X 'apt-get update -qq >/dev/null 2>&1 && apt-get install -y -qq git curl sudo >/dev/null 2>&1 && echo "S0 ok: git+curl installed"' | tee "$LOG/s0-base.log"

step "S0b: docker pre-installed + daemon running (the documented prerequisite state)"
X 'curl -fsSL https://get.docker.com | sh >/dev/null 2>&1; nohup dockerd >/tmp/dockerd.log 2>&1 & sleep 10; docker info --format "daemon: {{.ServerVersion}}"' | tee "$LOG/s0b-docker.log"

step "U1: fresh install @ $FROM_REF ($TOOLS)"
XC "curl -fsSL https://raw.githubusercontent.com/wallacelw/oh-my-coding-maas-gateway/$(echo "$FROM_REF" | sed 's|^origin/||')/scripts/bootstrap.sh | HUAWEI_MAAS_API_KEY='$KEY' bash -s -- -y --tool=$TOOLS" \
  | sed -E "s/$KEY/***MASKED***/g" > "$LOG/u1-fresh.log"
U1_RC=$?
echo "U1 exit: $U1_RC"
tail -3 "$LOG/u1-fresh.log"
[ "$U1_RC" -ne 0 ] && { echo "U1 FAILED — see $LOG/u1-fresh.log"; exit 1; }
X 'cd /home/oh-my-coding-maas-gateway && docker compose ps --format "{{.Name}} {{.State}}" 2>/dev/null; test -f .env && echo ".env present"' | tee "$LOG/u1-state.log"

step "U2: the upgrade to $TO_REF over the $FROM_REF state"
X 'cd /home/oh-my-coding-maas-gateway && sed -E "s/(=\"[^\"]{4})[^\"]*/\1***/" .env' > "$LOG/u2-env-before.log"
X "cd /home/oh-my-coding-maas-gateway && git fetch origin $(echo "$TO_REF" | sed 's|^origin/||') && git checkout $(echo "$TO_REF" | sed 's|^origin/||') 2>&1 | tail -1" | tee -a "$LOG/u2-upgrade.log"
XC "cd /home/oh-my-coding-maas-gateway && HUAWEI_MAAS_API_KEY='$KEY' ./scripts/bootstrap.sh -y --tool=$TOOLS" \
  | sed -E "s/$KEY/***MASKED***/g" > "$LOG/u2-upgrade.log"
U2_RC=$?
echo "U2 exit: $U2_RC"
tail -3 "$LOG/u2-upgrade.log"
if [ "$U2_RC" -ne 0 ]; then
  step "U2 DIAGNOSTICS (captured before cleanup)"
  X 'docker inspect litellm_pg_db --format "State={{.State.Status}} OOMKilled={{.State.OOMKilled}} RestartCount={{.RestartCount}} Health={{.State.Health.Status}}" 2>/dev/null' | tee "$LOG/u2-db-inspect.log"
  X 'docker logs litellm_pg_db --tail 30 2>&1' | tee "$LOG/u2-db-logs.log"
fi

step "U2 assertions: .env preservation + the credential record + validation"
X 'cd /home/oh-my-coding-maas-gateway && sed -E "s/(=\"[^\"]{4})[^\"]*/\1***/" .env' > "$LOG/u2-env-after.log"
echo "── .env before vs after (the var-set delta should be only the expected additions):"
diff <(grep -E '^[A-Z_]+=' "$LOG/u2-env-before.log" | sed 's/=.*//' | sort) \
     <(grep -E '^[A-Z_]+=' "$LOG/u2-env-after.log" | sed 's/=.*//' | sort) && echo "  var sets: identical" || echo "  (delta above — verify it is exactly the expected)"
echo "── the full validation (tools on PATH — no vacuous section skips):"
XC 'export PATH="$HOME/.opencode/bin:$HOME/.bun/bin:$HOME/.local/bin:$HOME/.pi/agent/bin:$PATH"; cd /home/oh-my-coding-maas-gateway && ./scripts/05_validate.sh' | tee "$LOG/u2-validate.log"

if [ "$KEEP" = true ]; then
  step "LIFECYCLE COMPLETE (sandbox kept: $CID) — U1=$U1_RC U2=$U2_RC"
  trap - EXIT
  echo "The sandbox is up; exec in with: docker exec -it $CID bash"
  exit 0
fi

step "U3: full uninstall (--all --yes — the real removal paths)"
X 'cd /home/oh-my-coding-maas-gateway && ./scripts/uninstall.sh --all --yes' > "$LOG/u3-uninstall.log" 2>&1
U3_RC=$?
echo "U3 exit: $U3_RC"
tail -3 "$LOG/u3-uninstall.log"
step "U3 evidence: the post-state"
X 'docker ps -a --format "{{.Names}}" | grep -c litellm || echo "0 litellm containers"; ls ~/.config/opencode/opencode.json ~/.codex/config.toml ~/.claude/settings.json ~/.pi/agent/models.json 2>/dev/null | wc -l' | tee "$LOG/u3-state.log"

echo ""
step "LIFECYCLE COMPLETE: U1=$U1_RC U2=$U2_RC U3=$U3_RC (logs: $LOG)"
[ "$U1_RC" -ne 0 ] || [ "$U2_RC" -ne 0 ] || [ "$U3_RC" -ne 0 ] && exit 1
exit 0
