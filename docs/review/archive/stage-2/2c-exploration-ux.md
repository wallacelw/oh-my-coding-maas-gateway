# Stage 2c — Exploration UX (dossier)

Status: **IMPLEMENTED — gate approved; Stage 2 CLOSED at 2.3.0** (2026-12-15)
Built: 2026-12-15 · branch `opencode-v2` @ `aa65f7c` (VERSION 2.2.0)

## Evidence base

- **Live** (2026-12-15): three tools already route through the gateway
  (`opencode`, `claude-code`, `pi` — plus the health-check alias and
  "None" = master-key smoke-test requests). Variables verified in 2b:
  `$model` / `$provider` / `$window` (1m/5m/15m/1h), 30 s refresh,
  now-1h default. Grafana Explore available at
  `http://127.0.0.1:3000/explore` with the provisioned Prometheus
  datasource (uid `prometheus`).
- **The 2b audit's metric map**: the request/spend/token families,
  the two cache families (LiteLLM response cache vs provider prompt
  cache), the six latency histograms, the deployment state/limits —
  all semantics documented in the 2b dossier.

## 2. Items for decision

### 2c-1 [PROPOSE] Add an ad-hoc filter variable to the dashboard

A Grafana **ad-hoc filter** variable (type `adhoc`, datasource
`prometheus`) lets you filter **every panel interactively by any
label** — `api_key_alias=opencode`, `model=glm-5.3`,
`status_code=429` — with **zero expression changes** (ad-hoc filters
apply automatically to all queries on the datasource). With three
tools active and more coming in Stage 3, this is the exploration
upgrade: per-tool or per-status views on demand, without a second
dashboard.

### 2c-2 [PROPOSE] REFERENCE "Exploring metrics" section

Addresses the original stage-2 goal ("how the metrics are being
explored"): a metric-family reference table (from the 2b audit —
including the two cache families and the latency histogram
semantics), a query cookbook (the 2a verification-kit queries plus
exploration one-liners: per-tool spend, per-status errors, cache
ratios), and the Explore workflow. Everything needed to answer
questions ad-hoc without reading source code.

### 2c-3 [QUESTION] Second dashboard (per-tool spend) — recommend defer

Three tools are active, but the current dashboard's "Spend by tool"
pie + table and the ad-hoc filters (2c-1) already answer per-tool
questions. A dedicated per-tool dashboard earns its keep when
per-tool exploration is a daily need — revisit after Stage 3
(installs/updates the tools and their traffic mix).

### 2c-4 [KEEP] Variables, refresh, ranges

`$model`/`$provider`/`$window`, 30 s refresh, now-1h default —
verified sound in the 2b audit.

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 2c-1 | main.json (one templating variable) |
| 2c-2 | REFERENCE.md (one section) |

Validation: dashboard reloads with the ad-hoc filter present and
functional (screenshot/API check); REFERENCE renders; 05 full pass.

## 4. Questions for this gate

1. **2c-1**: add the ad-hoc filter variable?
2. **2c-2**: add the "Exploring metrics" REFERENCE section?
3. **2c-3**: defer the second dashboard (recommended)?

## 5. Gate decisions & implementation record (2026-12-15)

**Decisions (user):** approved all — ad-hoc filter, REFERENCE section,
second dashboard deferred; Stage 2 closed at **2.3.0** (MINOR).

**Implemented:**

- `main.json`: ad-hoc filter variable added (type `adhoc`, Prometheus
  datasource) — verified live via the Grafana API alongside
  `$model`/`$provider`/`$window`.
- `REFERENCE.md`: new "Exploring metrics" section (the metric-family
  table from the 2b audit, the query cookbook, the Explore workflow,
  the verification quick-checks); the Observability dashboard
  description updated to the post-2b reality (43 panels, the Cache
  row's new composition, the ad-hoc variable, the `/metrics` 307
  note).

**Validation evidence (2026-12-15):** the ad-hoc variable is live in
the dashboard; `./scripts/05_validate.sh --skip-codex` → **169 passed,
0 failed, 1 warning out of 170** (the known rea BYO-engines note).
