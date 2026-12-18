# Stage 1b — Load balancing & router resilience (dossier)

Status: **IMPLEMENTED — awaiting evidence gate** (decisions 2026-12-12)
Built: 2026-12-12 · branch `opencode-v2` @ `9187003` (VERSION 2.1.2)

## Evidence base

- **Live**: current `router_settings` (below), single worker confirmed (no
  `NUM_WORKERS` set; 1 python process in the container), proxy-level burst
  experiment (this dossier §3).
- **Upstream reality** (1a, empirically verified): 100 RPM / 2M TPM per
  account per model, 4 QPS burst cap (`ModelArts.81101`), sticky stability
  protection (`ModelArts.81111`) that punishes 429 storms.
- **LiteLLM v1.113.1 docs + source** (research report, 2026-12-12):
  docs.litellm.ai (routing, load_balancing, reliability, router/learn/*,
  redis_requirements, config_settings, error_codes) and the `v1.113.1` tag
  source (`router_strategy/lowest_tpm_rpm_v2.py`,
  `router_utils/cooldown_handlers.py`, `router_api.py`, `types/router.py`).

## 1. Current state

```yaml
router_settings:
  routing_strategy: usage-based-routing-v2
  num_retries: 6
  cooldown_time: 60
  allowed_fails: 1
  enable_pre_call_checks: true
  allowed_fails_policy:
    RateLimitErrorAllowedFails: 3
```

Topology after 1a: each `model_name` (`glm-5.3`, `claude-glm-5.3`,
`deepseek-v4.1-flash-1017`, `claude-deepseek-v4.1-flash-1017`) has exactly
**one** deployment. There is no load *spreading* left — the strategy's job
is capacity accounting, and the retry/cooldown machinery's job is failure
containment. All current values were tuned for the old 3-key pool.

## 2. What the research established

1. **Strategy mechanics with one deployment**: `simple-shuffle` (default) is
   a no-op pick; `least-busy`/`latency-based` likewise. Only
   `usage-based-routing-v2` reads the deployment's per-minute TPM/RPM and
   **skips it when the request won't fit** (`lowest_tpm_rpm_v2.py:466-476`) —
   the local load-shedding that keeps us from overshooting into 81111
   territory. It runs in-memory for a single instance (no Redis needed).
2. **`enable_pre_call_checks` does NOT enforce tpm/rpm** — it filters
   context-window overflow, region, and parameter support only. Our config
   comment is accurate; the misconception is worth recording so nobody
   "simplifies" to simple-shuffle expecting the checks to keep TPM control.
   Hard limits under any strategy would need
   `optional_pre_call_checks: [enforce_model_rate_limits]` (separate knob).
3. **Retry semantics with a lone deployment**: the router is the only retry
   loop; a failed-but-not-cooled lone deployment IS retried (retry-skip
   applies "only while something else remains"). Waits honor upstream
   `Retry-After` (up to 60 s) or exponential backoff 0.5→8 s + jitter.
   Huawei sends no `Retry-After` (verified in the 1a captures) — our retry
   chains are the fast-backoff kind.
4. **The lone-deployment protection** (`cooldown_handlers.py:559-657`): by
   default LiteLLM **never cools down the only deployment of a group** —
   "cooling down the only deployment of a group would fail every request
   for that group". BUT the protection checks
   `allowed_fails_for(exception)` — and **setting
   `RateLimitErrorAllowedFails` bypasses it for 429s**. Our current
   `RateLimitErrorAllowedFails: 3` therefore *defeats* the safeguard: the
   4th rate-limit failure within the window benches the sole deployment
   for `cooldown_time` = 60 s → full-model outage.
5. **Fallbacks** cross `model_name`s, compose with cooldowns (a
   `RouterRateLimitError` enters the fallback walk "like any rate limit"),
   and are gated by `enforce_fallback_model_access` (default true — client
   keys must be granted the fallback model; ours are). Caveat: fallbacks
   that cross API formats drop Anthropic thinking blocks (reasoning
   continuity); **same-format pairs avoid this** (OpenAI→OpenAI,
   Anthropic→Anthropic). Note: configuring a fallback flips
   `is_lone_deployment` off — the primary becomes coolable and fails over
   (which is the point).
6. **Workers**: router state is per worker process without Redis. The
   image defaults to 1 worker (confirmed live). With N workers and no
   Redis, each tracks TPM independently → up to N× the declared ceiling
   admitted — blowing past the real account pool. Keep 1 worker, or add
   Redis if ever scaling workers.

## 3. Empirical evidence (proxy-level burst, 2026-12-12)

8 concurrent tiny requests via the proxy to `deepseek-v4.1-flash-1017`
(the session model, glm-5.3, deliberately untouched):

- **4 × 200, 4 × 429** — exactly the 4 QPS cap passed; the rest surfaced
  as client-visible `RateLimitError` after ~1.35 s of retry churn
  (6 retries each, all against the same deployment — ~28 upstream calls
  from 4 requests: **retries amplify the very storm that causes them**).
- Follow-up request: **429 in 0.03 s** — "No deployments available for
  selected model, Try again in 60 seconds. All deployments for selected
  model are in cooldown." (the `RateLimitErrorAllowedFails: 3` bench
  fired, exactly as the source predicts).
- After 62 s: clean recovery (200 in ~2 s).

So today, a 1-second burst >4 concurrent costs: a burst of client 429s,
~7× upstream amplification, and then a **60-second full-model outage**.

## 4. Items for decision

### 1b-1 [PROPOSE] Keep `usage-based-routing-v2`

It is the only strategy that sheds load locally (TPM/RPM-fit skipping) —
our protection against overshooting into 81111 sticky throttling. The
docs' "use simple-shuffle for performance" guidance targets multi-instance
Redis setups; ours is in-memory single-instance. Switching to
`simple-shuffle` would discard local shedding and leave only upstream 429s
+ retries. `--routing-strategy=` override stays.

### 1b-2 [PROPOSE] Remove `allowed_fails_policy.RateLimitErrorAllowedFails`

The central fix. It bypasses the lone-deployment protection and converts
bursts into 60 s outages (empirically confirmed, §3). Removing it restores
the built-in safeguard: 429s never bench the sole deployment — they
surface to the client (after retries) while the deployment stays serving.

### 1b-3 [PROPOSE] `cooldown_time: 60 → 5` (the LiteLLM default)

Bounds any cooldown's blast radius to 5 s. With 1b-2 approved it is inert
for 429s (no policy → no bench), but it matters for non-429 failures if
fallbacks (1b-5) are added, and it is the correct default regardless.
(Provider `Retry-After` would override it when present; Huawei sends none.)

### 1b-4 [PROPOSE] `num_retries: 6 → 2` (router level)

With one deployment, 6 retries re-hit the same upstream and amplify QPS
storms (~7× observed). 2 retries still absorbs sub-second blips (the
4 QPS window rolls every second) without the churn. The proxy-level
`litellm_settings.num_retries: 3` (per-call SDK default) is unchanged.

### 1b-5 [QUESTION] Add same-format fallbacks?

```yaml
fallbacks:
  - glm-5.3: ["deepseek-v4.1-flash-1017"]
  - claude-glm-5.3: ["claude-deepseek-v4.1-flash-1017"]
```

The research: fallbacks are "the only real way to get resilience from a
1-deployment-per-model pool" — a saturated/cooling primary fails over
instead of erroring. Same-format pairs avoid the thinking-block loss.
Our virtual keys grant all models, so the access gate passes.

**Trade-off**: silent model substitution. When glm's pool is exhausted,
tools get deepseek answers (cheaper, different capability profile) with no
error. For a coding gateway that could surprise; for availability it is
the difference between degraded service and hard 429s. Note that
configuring fallbacks makes the primary coolable again (that is the
mechanism), so 1b-3's 5 s cooldown becomes the failover window.

### 1b-6 [PROPOSE] Document the worker caveat

REFERENCE note: keep `NUM_WORKERS` unset (1 worker) — N workers without
Redis split the per-minute TPM accounting N ways and can admit N× the
declared ceiling against the real account pool. Redis (phase 1e decision)
would be required to scale workers safely.

### 1b-7 [PROPOSE] Fix the stale compose comment

`docker-compose.yml`'s env_file note still justifies wholesale env
injection with "(2) HUAWEI_MAAS_API_KEY_* count is dynamic so can't
enumerate" — obsolete since 1a. Reword (the single-key var could now be
enumerated, but wholesale injection remains the simpler, working design).

### 1b-8 [KEEP] `enable_pre_call_checks: true`

Does what it says (context-window filtering); now documented as NOT a
tpm/rpm control (§2.2) so the comment stays accurate.

### 1b-9 [KEEP] `allowed_fails: 1`

Inert for the lone deployment while no policy is set (protection applies
to all error types); becomes a sane 5 s circuit-breaker for non-429
failures if fallbacks are added.

## 5. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 1b-1 | none (keep; dossier records the justification) |
| 1b-2/3/4 | `02_litellm.sh` router_settings emission |
| 1b-5 | `02_litellm.sh` fallbacks emission (if approved) |
| 1b-6 | REFERENCE.md (routing section) |
| 1b-7 | docker-compose.yml comment |

Validation: regen config + restart; re-run the §3 burst experiment and
expect: 4×200 + 4×429 as before, but **no "No deployments available"
outage** (follow-up request succeeds); if fallbacks approved, a forced
primary failure fails over to the fallback model (verify via response
`model` field); `./scripts/05_validate.sh --skip-codex` full pass.

## 6. Questions for this gate

1. **1b-1**: keep `usage-based-routing-v2` (recommended) or switch to
   `simple-shuffle`?
2. **1b-2/3/4**: apply the parameter package — remove the rate-limit
   policy, `cooldown_time: 5`, `num_retries: 2`?
3. **1b-5**: add same-format fallbacks (with the silent-substitution
   trade-off) or keep no fallbacks?
4. **1b-6/7**: apply the two documentation/comment fixes?

## 7. Gate decisions & implementation record (2026-12-12)

**Decisions (user, per-item):**

- **1b-1**: **switch to `simple-shuffle`** (over the keep recommendation)
  — the upstream becomes the rate-limit enforcer; no local TPM shedding.
  Deliberate: fail fast, keep the machinery minimal.
- **1b-2/3/4**: parameter package applied — `RateLimitErrorAllowedFails`
  removed (restores the lone-deployment protection), `cooldown_time: 5`,
  router `num_retries: 2`.
- **1b-5**: **no fallbacks** — a saturated primary surfaces 429s honestly;
  can be added later without touching anything else.
- **1b-6/7**: both documentation fixes applied.

**Implemented:**

- `02_litellm.sh`: `ROUTING_STRATEGY` default → `simple-shuffle`
  (`--routing-strategy=` override retained); router_settings emission —
  `num_retries: 2`, `cooldown_time: 5`, `allowed_fails_policy` block
  removed, comments state the semantics (upstream enforces; lone-deployment
  protection; pre-call checks are not a tpm/rpm control).
- `05_validate.sh`: router checks rewritten — the strategy check echoes the
  configured value; the rate-limit-policy check **inverted** (its presence
  now FAILS: any `RateLimitErrorAllowedFails` bypasses the lone-deployment
  protection).
- `REFERENCE.md`: Load Balancing section rewritten for simple-shuffle
  (upstream-enforcer semantics, declared-pool metadata, failure behavior)
  + the worker caveat (keep `NUM_WORKERS` unset; N workers without Redis =
  N× TPM overshoot); settings-table rows; config example; opencode
  fallback-note prose.
- `docker-compose.yml`: obsolete multi-key env rationale comment fixed.
- Live box: config regenerated, LiteLLM restarted, healthy (~20 s).

**Validation evidence (2026-12-12):**

- Burst experiment re-run (same 8-concurrent deepseek test as §3):
  **8 × 200, zero client-visible errors, no bench, no outage** (worst
  latency 3.67 s) — versus the pre-fix behavior of 4 × 429 + a 60 s
  benched outage. Mechanism confirmed: without the policy, a 429'd first
  attempt retries into the next QPS window and succeeds; previously the
  bench fired mid-retry-chain and killed the remaining attempts.
- `./scripts/05_validate.sh --skip-codex` → **168 passed, 0 failed,
  1 warning out of 169** (two consecutive clean runs; the warning is the
  known rea BYO-engines note; one transient failure appeared in the run
  executed immediately after the restart + burst test — settling, clean
  on every subsequent run).
- Router checks: "routing_strategy configured (simple-shuffle)",
  "no rate-limit allowed_fails_policy (lone-deployment protection
  active)", "pricing drift: catalog matches" — all passing.
