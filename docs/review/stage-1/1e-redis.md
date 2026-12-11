# Stage 1e — Redis: add-or-not (dossier)

Status: **IMPLEMENTED — gate approved** (decisions 2026-12-12)
Built: 2026-12-12 · branch `opencode-v2` @ `9952464` (VERSION 2.1.2)

## Evidence base

- **LiteLLM docs** (redis_requirements, caching, caching_settings,
  caching_semantic, caching_redis, redis_sizing, alerting — research
  report 2026-12-12): the official "What breaks without Redis" inventory,
  response-cache mechanics, auth-cache behavior, sizing tiers.
- **Our shape** (verified live across 1a–1d): single instance, **1
  worker** (confirmed), `simple-shuffle` routing (no shared routing
  state), spend-log cleanup via the Postgres `LiteLLM_ScheduledJobRun`
  advisory-lock path, ~3K requests/day, `LITELLM_DISABLE_NO_REDIS_WARNING:
  true` already set in compose.

## 1. What the docs establish

1. **The rule**: "Use Redis when you run more than one worker process,
   either through `--num_workers` or multiple replicas." We run exactly
   one. Every row in the "What breaks without Redis" table describes
   *per-worker divergence* — rate limits multiplied by worker count,
   per-worker budget overshoot, cooldowns not shared, cache entries
   local. **With one worker there is no second copy to diverge: nothing
   degrades.**
2. **Spend-log cleanup** (our 1d addition) "coordinates through the
   `LiteLLM_ScheduledJobRun` table in Postgres and runs once per schedule
   **with or without Redis**" — the documented exception to the
   Redis-pod-lock rule.
3. **Response caching vs our traffic**:
   - Exact-match caches "key on a hash of the whole request, so **any
     change to the conversation is a miss**" — coding agents resend the
     evolving conversation every turn → near-zero hit rate.
   - Semantic caching "is a **poor fit for multi-turn or agentic
     workloads (coding agents, tool-calling loops…)**. Each new turn
     matches the previous turn's cached entry and the client replays a
     stale response… usually shows up as an agent repeating the same
     tool call over and over." (Actively harmful, not just useless.)
   - The layer that actually fires for coding agents is **provider-side
     prompt caching** (stable prefix: system prompt, tools, repo
     context → `cache_read` at ~10% of input price — verified in 1a
     pricing and visible in our live traffic: ~113K cached tokens per
     request). LiteLLM response caching is a different layer (full-hit
     short-circuit before the provider call), not a substitute.
4. **Virtual-key auth caching** (`enable_redis_auth_cache`): mirrors the
   in-memory auth cache into Redis "so workers and replicas share
   cached auth entries" — only meaningful once there *are* replicas. At
   1 worker, the default in-memory cache (60 s TTL, 200 entries) already
   prevents per-request DB lookups; our key count is far below the cap.
5. **Alerting** (Slack/webhook): **no Redis dependency** — pure env +
   config (relevant for 1f).
6. **Sizing**: published tiers start at "up to 1K RPS" (~10 GB usable
   managed); no minimal-footprint guidance exists — a sub-1K-RPS
   self-hosted container is plausible but undocumented.

## 2. Items for decision

### 1e-1 [PROPOSE] Do not add Redis

We are the canonical single-worker case the docs explicitly exempt.
Nothing in our stack degrades without it; adding it would grow the
surface (another container, secret, volume, upgrade path) for zero
functional gain at this shape.

### 1e-2 [PROPOSE] Document the trigger conditions

REFERENCE note — when Redis *would* be needed (each maps to a
documented failure without it):

1. `NUM_WORKERS > 1` or a second replica (rate limits/budgets/cooldowns
   split per worker; jobs multi-run) — the primary trigger.
2. Semantic caching adopted (Redis outright — and even then agentic
   keys must be excluded).
3. Shared exact-match response caching across workers.
4. ~1K RPS / 10+ instances → the Redis transaction buffer for spend
   writes.
5. Multi-pod background-job election without `LITELLM_JOB_ROLE`.

### 1e-3 [KEEP] `LITELLM_DISABLE_NO_REDIS_WARNING: true`

Docs-sanctioned exactly for deliberate single-worker deployments ("Set it
only on single-worker deployments"). The UI banner stays hidden for the
right reason.

### 1e-4 [PROPOSE] Do not enable response caching

Exact-match: near-zero hits on agentic traffic (whole-request hash
changes every turn). Semantic: documented to replay stale responses and
cause tool-call loops on coding agents. The real savings layer —
provider prompt caching — is already active and priced correctly (1a).

### 1e-5 [KEEP] No auth-cache change

`enable_redis_auth_cache` shares auth entries across replicas; at 1
worker the in-memory cache (60 s TTL, 200-entry cap ≫ our key count)
already covers it.

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 1e-2 | REFERENCE.md (a Redis section: why not deployed + trigger conditions) |

No code or config changes. Validation: `./scripts/05_validate.sh
--skip-codex` full pass (docs-only change; run to confirm nothing
regressed).

## 4. Questions for this gate

1. **1e-1**: confirm the no-Redis decision?
2. **1e-2**: add the REFERENCE note (trigger conditions)?
3. **1e-4**: confirm no response caching (provider prompt caching
   already carries the savings)?

## 3. Gate decisions & implementation record (2026-12-12)

**Decisions (user):** approved all — no Redis, REFERENCE note added, no
response caching.

**Implemented:** REFERENCE.md gained a "Redis" section (the single-worker
rationale, the response-caching analysis, and the five trigger
conditions). No code or config changes.

**Validation:** `./scripts/05_validate.sh --skip-codex` → 168 passed,
0 failed, 1 warning out of 169 (docs-only change; nothing regressed).
