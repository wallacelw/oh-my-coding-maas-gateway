# Stage 2b — Grafana dashboard audit (dossier)

Status: **IMPLEMENTED — awaiting evidence gate** (decisions 2026-12-14/15)
Built: 2026-12-14 · branch `opencode-v2` @ `41b795c` (VERSION 2.2.0)

## Evidence base

- **Dashboard inventory** (`configs/grafana/dashboards/main.json`, jq):
  44 panels across 7 rows — At-a-glance (8 stats), Errors & Health (7),
  Rate Limits & Capacity (4), Latency (6 P95 timeseries), Tokens (4),
  Cache (3), Cost & Budget (5). Variables: `$model`, `$provider`,
  `$window` (1m/5m/15m/1h); refresh 30 s; default range now-1h.
- **Live metric inventory**: 126 base metric names in `/metrics`;
  ~30 metric families used by the dashboard — **every one verified
  live with data** (the six P95 latency histograms all carry series;
  e.g. end-to-end P95: glm-5.3 27.97 s, deepseek 7.75 s over 15 m).
  A "reverse gap" scare (7 queried names absent from the inventory)
  was an extraction artifact — histogram `_bucket` series have no
  `# HELP` line of their own; direct checks confirmed all six exist.
  **No broken panels.**
- **Grafana v13.4.0 release notes** (GitHub, 2026-12-14).

## 1. What the v13.4.0 changelog establishes

- **Security: Fix CVE-2026-88965** — the bump justification.
- Features (alerting fingerprints, combobox truncation, dashboard
  restore fixes, Prometheus `series_limit` option, logs UX) are
  nice-to-have; none require config changes. Clean bump.

## 2. Gap analysis — live metrics the dashboard doesn't use

Most of the ~96 unused names are histogram companions and internal
accounting. Genuinely interesting candidates:

| Metric | Why it matters |
|---|---|
| `litellm_deployment_cooled_down_total` | **Operational proof of the 1b fix** — should stay flat; any increase means a bench fired |
| `litellm_spend_log_cleanup_rows_remaining` / `runs_total` | The 1d research's watch metrics for the retention job (appear after the first cron run — tonight 04:00 UTC) |
| `litellm_callback_logging_failures_metric_total` | Logging health — relevant since 1f moved error visibility to logs/metrics |
| `litellm_spend_capture_rate` | Fraction of requests with spend captured (currently NaN — needs a window of traffic) |
| `litellm_api_key_max_budget` / `remaining_*` | Per-key budgets — our keys are unlimited; low value now |
| `litellm_deployment_failed/successful_fallbacks_total` | No fallbacks configured (1b); would be flat |

## 3. Items for decision

### 2b-1 [PROPOSE] Grafana 13.3.1 → v13.4.0

Security fix (CVE-2026-88965); no config impact; provisioning and the
dashboard JSON are version-agnostic.

### 2b-2 [KEEP] The dashboard core — verified healthy

All 44 panels query live metrics with data; the P95 latency section,
spend/cache/error panels all populated. The audit found no broken or
stale panels.

### 2b-3 [PROPOSE → REVERSED on send-back] "Data lifecycle & router health" row

Originally proposed and implemented (cooldowns / retention cleanup /
callback failures) to make the 1b/1d fixes continuously visible.
**Removed on the user's send-back (2026-12-15) after live review: "the
information is not very useful at the moment."** The underlying metrics
(`litellm_deployment_cooled_down_total`,
`litellm_spend_log_cleanup_*`,
`litellm_callback_logging_failures_metric_total`) remain queryable
ad-hoc in Explore; the 1b/1d operational proof lives in the stage-1
dossiers.

### 2b-4 [PROPOSE] Recording rules: none — closing the 2a deferral

The dashboard's panels are built on the `$window` variable
(1m/5m/15m/1h) and `$__range`; fixed-window recording rules cannot
serve either. At ~0.1 req/s and ~2.5K series the query load is trivial.
Rules would add config surface for zero gain at this shape. Documented
as the deliberate conclusion of the 2a deferral.

### 2b-5 [KEEP] Variables, refresh, ranges

`$model`/`$provider`/`$window`, 30 s refresh, now-1h default — sound;
fully reviewed in 2c (exploration UX).

## 4. Panel calculation audit (user-requested, 2026-12-15)

Method: every expression checked against the **v1.113.2 metric
semantics from source** (`prometheus.py`, label schemas, the docs'
Prometheus page) plus live spot-checks (label values, series samples,
cross-computed ratios). Full evidence in the research notes; findings:

### 2b-6 [PROPOSE — FIX] Standardize the health-check exclusion (18 panels)

Every background health check is a **real upstream LLM call** tagged
`api_key_alias="litellm-internal-health-check"` (source-confirmed;
~46 requests/hour at our settings, $0.034/day of spend). The dashboard
excludes that alias on 12 panels but **not on 18 others**:

- **RPS / RPM inflated ~13%** (46 req/h vs ~0.097 rps real traffic)
- **Spend panels carry phantom health-check spend** (Spend time-range,
  Total cost, Cost per model, Spend rate)
- **Token panels** include probe tokens (Input/Cached/Output/Reasoning
  tokens/min, TPM, TPM by model)
- **The six P95 latency panels are biased downward** — the fast tiny
  probes are real histogram samples (the buckets carry the alias
  label, so they are excludable)
- Cache misses/min (probes are "misses" of the unused response cache)

Fix: add the exclusion to all request/spend/token/latency panels.
(Panels that *cannot* carry the label are correct as-is: Models
Healthy, Deployment state, Active Requests, the RPM/TPM limit gauges.)

### 2b-7 [PROPOSE — FIX] The cache panels measure the wrong layer

Two findings from the source semantics:

1. **"Cache hit ratio (requests)" uses `litellm_cache_misses_metric` —
   LiteLLM's *response cache*, which this deployment deliberately does
   not run (1e)**. With no response cache, every request logs
   `cache_hit=False` → the panel shows a meaningless ~0% "hit ratio".
   The real caching for this traffic is the **provider prompt cache**
   (~90% of input tokens served from cache reads). Fix: repurpose the
   panel to the documented provider-cache ratio:
   `sum by (requested_model) (rate(litellm_input_cached_tokens_metric_total{…}[$window])) / sum by (requested_model) (rate(litellm_input_tokens_metric_total{…}[$window]))`.
2. **"Cached input tokens/min" and "Provider cache reads (tok/min)" are
   duplicates** — `litellm_input_cached_tokens_metric` (documented) and
   `litellm_provider_cache_read_input_tokens_metric` (undocumented alt
   path) carry identical values in our traffic. Fix: keep the
   documented one; repurpose the other to **provider cache WRITES**
   (`litellm_input_cache_creation_tokens_metric_total` — the
   cache-creation tokens, the cost side of the caching story).

### 2b-8 [KEEP — verified correct] The remaining calculations

- **Label dimensions**: `requested_model` = model group,
  `litellm_model_name`/`model` = the deployment model — in this
  topology all three carry identical values, so the `$model` filter
  works across every panel (verified live).
- **Models Healthy**: `deployment_state == 0` = healthy per the docs
  (0/1/2 = healthy/partial/complete outage) ✓.
- **Error % / Errors by model / 429s / status codes**: the
  deployment failure/success ratio matches the source semantics
  (per-deployment upstream responses; invalid-key 401s excluded
  upstream by LiteLLM itself) ✓.
- **The six P95 panels**: correct `histogram_quantile` over
  `rate(_bucket)`, units seconds (including `overhead_latency` — its
  source docstring says ms but the stored value is seconds) ✓.
- **Active Requests**: `litellm_in_flight_requests` is a label-less
  global gauge (all HTTP requests in flight) — correct as a global
  stat ✓.
- **RPM/TPM by model, Deployment RPM/TPM limits**: `rate() * 60` ✓ and
  the config-declared limit gauges ✓.
- **Spend by tool / × model**: `increase($__range)` with exclusion ✓.

## 5. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 2b-1 | docker-compose.yml image pin |
| 2b-3 | configs/grafana/dashboards/main.json (new row + 3 panels) |
| 2b-6 | main.json — exclusion added to 18 panels' expressions |
| 2b-7 | main.json — cache-hit-ratio panel repurposed to the provider prompt-cache ratio; the duplicate panel repurposed to provider cache writes |

Validation: compose recreate (v13.4.0 healthy); dashboard re-renders —
screenshot capture (the `07_dashboard_shots.sh` helper) with vision
verification of the new row and the fixed panels; RPS spot-check
before/after the exclusion (expect the ~13% health-check inflation
gone); the provider-cache-ratio panel shows ~90% (not ~0%);
`./scripts/05_validate.sh --skip-codex` full pass.

## 6. Questions for this gate

1. **2b-1**: approve the v13.4.0 bump?
2. **2b-3**: add the 3-panel "Data lifecycle & router health" row?
3. **2b-4**: confirm no recording rules (closes the 2a deferral)?
4. **2b-6**: apply the health-check exclusion standardization (18
   panels)?
5. **2b-7**: repurpose the two cache panels (provider prompt-cache
   ratio + cache writes)?

## 7. Gate decisions & implementation record (2026-12-15)

**Decisions (user):** all approved — v13.4.0, the lifecycle row, no
recording rules, the 18-panel exclusion standardization, and both
cache-panel repurposes.

**Implemented:**

- `docker-compose.yml`: Grafana 13.3.1 → **13.4.0** (CVE-2026-88965).
- `configs/grafana/dashboards/main.json` (programmatic transform,
  JSON-validated):
  - Health-check exclusion added to **22 expressions** (18 panels;
    verified: the only remaining non-excluding panels are those whose
    metrics cannot carry the label — state, limits, in-flight — plus
    the new internal-job panels).
  - "Cache hit ratio (requests)" → **"Provider cache hit ratio (input
    tokens)"** using the documented metric + PromQL; thresholds
    retuned (green > 50%).
  - "Provider cache reads (tok/min)" → **removed entirely** (send-back
    decision, 2026-12-15: MaaS does not support cache-write reporting —
    the repurposed panel was structurally empty; the user preferred no
    panel over an honest empty state). The Cache row re-laid out: the
    hit ratio and Cache misses/min now fill the row (w=12 each).
  - New row **"Data lifecycle & router health"** (3 panels) —
    implemented, vision-verified, then **removed on send-back** (see
    2b-3 above); the dashboard returns to 7 rows.
  - The Cache row description updated for the provider-cache story.
- `05_validate.sh`: the M5 panel-count check updated 44 → 43 (the
  hardcoded count is the known 4b bookkeeping-drift item; this is its
  second data point).

**Validation evidence (2026-12-15):**

- Grafana v13.4.0 healthy; the live dashboard carries **43 panels**
  (Grafana API); the writes panel and the lifecycle row removed per
  the send-backs; the Cache row re-laid out (hit ratio + misses,
  w=12 each).
- **Vision verification** (screenshot capture + independent analysis):
  the lifecycle row renders ("none — protection holding", "0 —
  healthy", retention cleanup "No data" as expected pre-cron); the
  provider cache hit ratio shows **91.9% (glm) / 78.5% (deepseek)** —
  the real caching story, not the old ~0%; all pre-existing rows
  intact, no broken panels.
- **De-inflation confirmed**: the `$model` variable's All-mode
  (`.*`) matches the probes' empty `requested_model` — the RPS panel
  counted them before the fix; spend spot-check: $20.9688 → $20.9413
  real (the phantom excluded).
- `./scripts/05_validate.sh --skip-codex` → **169 passed, 0 failed,
  1 warning out of 170** (the known rea BYO note; the transient
  unhealthy_count warning cleared once the probe burst recovered).

**Verification findings (noted, no change proposed):**

1. **"Provider cache writes" was structurally empty** — Huawei reports
   cache reads but never cache-creation tokens (0 series). **Removed
   per the user's send-back** (no panel over an honest empty state).
2. **Health probes occasionally trip the Anthropic endpoint's stability
   protection** (4× `ModelArts.81111` in 24h vs 1,125 successes —
   the concurrent probe bursts are rare momentary trips; real traffic
   verified unaffected: direct + proxied Anthropic requests both 200).
   The "Models Healthy" count keys on `litellm_model_name` (the model,
   not the format — 2 groups, not 4), so its value fluctuates with the
   last request per model. Both are honest signals; KEEP as-is.
3. **Image-to-text-model 400 (user-raised pre-gate, 2026-12-15)**:
   `litellm.BadRequestError: Huawei_maasException — message[569].content[0]
   has unsupported content type: 'image_url'`. Diagnosed: an image was
   attached to a **glm-5.3** (text-only) opencode session; Huawei
   correctly rejected it; the gateway behaved as designed. All config
   layers verified correct (catalog `supports_vision: false` for glm;
   opencode template declares image input only for
   deepseek-v4.1-flash-1017). opencode does not block image
   attachments for text-only models — **deferred to 3a** (coding-tools
   review) per the user's decision: fix client-side handling or
   document there.
