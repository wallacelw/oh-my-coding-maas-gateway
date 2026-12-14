# Stage 2b — Grafana dashboard audit (dossier)

Status: **FOR REVIEW** — gate 2b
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

### 2b-3 [PROPOSE] Add a "Data lifecycle & router health" row (3 panels)

1. **Deployment cooldowns** — `litellm_deployment_cooled_down_total`
   (flat = the 1b protection holding; any step = a bench fired).
2. **Spend-log cleanup** — `litellm_spend_log_cleanup_rows_remaining`
   + `runs_total` (the 1d retention job's watch metrics; "No data"
   until the first cron run tonight, then live).
3. **Callback logging failures** —
   `litellm_callback_logging_failures_metric_total` (should stay 0).

This turns the 1b/1d fixes into continuously-visible operational
truth on the dashboard.

### 2b-4 [PROPOSE] Recording rules: none — closing the 2a deferral

The dashboard's panels are built on the `$window` variable
(1m/5m/15m/1h) and `$__range`; fixed-window recording rules cannot
serve either. At ~0.1 req/s and ~2.5K series the query load is trivial.
Rules would add config surface for zero gain at this shape. Documented
as the deliberate conclusion of the 2a deferral.

### 2b-5 [KEEP] Variables, refresh, ranges

`$model`/`$provider`/`$window`, 30 s refresh, now-1h default — sound;
fully reviewed in 2c (exploration UX).

## 4. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 2b-1 | docker-compose.yml image pin |
| 2b-3 | configs/grafana/dashboards/main.json (new row + 3 panels) |

Validation: compose recreate (v13.4.0 healthy); dashboard re-renders —
screenshot capture (the `07_dashboard_shots.sh` helper) with vision
verification of the new row; existing panels unaffected; 05 full pass.

## 5. Questions for this gate

1. **2b-1**: approve the v13.4.0 bump?
2. **2b-3**: add the 3-panel "Data lifecycle & router health" row?
3. **2b-4**: confirm no recording rules (closes the 2a deferral)?
