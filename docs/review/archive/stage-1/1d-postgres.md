# Stage 1d — PostgreSQL & data lifecycle (dossier)

Status: **IMPLEMENTED — awaiting evidence gate** (decisions 2026-12-12)
Built: 2026-12-12 · branch `opencode-v2` @ `9a1c871` (VERSION 2.1.2)

## Evidence base

- **Live DB** (psql, 2026-12-12): PostgreSQL 16.16 (musl/alpine), 2.6 GB
  total; `LiteLLM_SpendLogs` 2.4 GB / ~633K rows lifetime (~22K rows in
  the last 7 days); `LiteLLM_HealthCheckTable` 110 MB / 139K rows; 8/10
  pool connections in use.
- **Bloat diagnosis** (per-row column measurement, last 200 rows):
  `messages`/`response`/`proxy_server_request` are **empty** (prompts
  off, as designed); the bloat is `metadata` — **`model_map_information`
  averages 9.6 KB per row** (the deployment map copied into every
  request's log row). Growth: ~0.4–1.5 GB/month.
- **Backups**: `06_backup.sh` (pg_dump, chmod 600, prune to `--keep`, and
  restore path); one dump exists — 4.9 GB, taken pre-v1.113.1 upgrade;
  `backups/` is gitignored.
- **LiteLLM docs + v1.113.1 source** (research report, 2026-12-12):
  spend_logs_deletion, db_sizing, ui_logs, config_settings, prod.md;
  `schema.prisma`, `pyproject.toml` (Prisma 5.17.0).

## 1. What the research established

1. **The retention job exists only if you ask for it**: "With none set,
   nothing is ever deleted" — `maximum_spend_logs_retention_period`
   (unset = keep forever), plus `maximum_health_check_retention_period`
   (the only lever for HealthCheckTable, which never self-cleans).
2. **`spend_logs_metadata_fields: {exclude: [model_map_information]}`**
   is the documented lever for the per-row bloat ("about 7 KB" per the
   docs; 9.6 KB in our rows). Prompts are already off
   (`store_prompts_in_spend_logs: false` default; our payload columns are
   empty — verified).
3. **Deleting rows does not shrink the file** — only `VACUUM FULL` /
   `pg_repack` reclaims space (LiteLLM never runs these).
4. **Postgres 17/18**: LiteLLM publishes no supported-version matrix and
   ships Prisma 5.17.0, which predates PG 17 — "not documented" as
   supported. PG 16.16 is the **latest 16.x** (no 16.17 exists;
   17.12/18.7 exist as of Dec 2026). No LiteLLM-documented major-upgrade
   procedure; the practical path is dump/restore into a fresh volume.
5. **DB sizing**: docs size by sustained RPS (smallest tier: 1K RPS →
   4 vCPU/16 GB, 200 GB storage; 1–2 KB/request without prompts). Our
   volume (~3K requests/day) is negligible — this is a per-row bloat +
   retention problem, not a sizing problem.
6. **Pool**: default 10 per worker is documented-correct for 1 instance
   × 1 worker (recommended 10–20). No exhaustion evidence.
7. **Error logs**: `disable_error_logs` / `disable_pre_routing_error_logs`
   keep LLM exceptions out of the DB (prod.md; also a 1f candidate).

## 2. Items for decision

### 1d-1 [PROPOSE] Keep Postgres 16; pin the image

Already on the latest 16.x (16.16). PG 17/18: no LiteLLM support
statement, bundled Prisma predates 17, zero benefit for this workload —
stay. Pin `postgres:16-alpine` → `postgres:16.16-alpine3.25` for
reproducible restarts (consistent with the repo's exact-pin philosophy:
LiteLLM v1.113.1, Prometheus v3.16.0, Grafana 13.3.1; update.sh already
treats PostgreSQL as pinned/display-only). Patch bumps (16.17+) become
deliberate repo changes.

### 1d-2 [PROPOSE] Slim new spend-log rows

```yaml
general_settings:
  spend_logs_metadata_fields:
    exclude: [model_map_information]
```

Reclaims ~9.6 KB/row on all new rows (~90% of the metadata weight).
Keep `usage_object` (powers the cost breakdown in the UI). Prompts stay
off (verified).

### 1d-3 [PROPOSE] Retention/cleanup (currently: unbounded growth)

```yaml
general_settings:
  maximum_spend_logs_retention_period: "30d"   # user decision — see Q1
  maximum_spend_logs_cleanup_cron: "0 4 * * *" # 04:00 UTC (day-name caveat noted)
  maximum_health_check_retention_period: "7d"  # stops the 139K-row table
```

Defaults for batch/budget (1000/batch, 500 batches, 5m budget) are ample
at our volume. **Retention period is yours to choose** (see Q1).

### 1d-4 [PROPOSE] Keep error noise out of the DB

`disable_error_logs: True` + `disable_pre_routing_error_logs: True`
(prod.md recommendation; exceptions go to container logs/Prometheus
instead of bloat-prone DB rows). Also flagged for 1f — approving here
lands it.

### 1d-5 [PROPOSE] One-time reclaim of the existing 2.6 GB

1. Enable retention (1d-3) → the cleanup job deletes the backlog
   beyond the window within a run or two.
2. `VACUUM FULL "LiteLLM_SpendLogs"` (+ HealthCheckTable) in a quiet
   window — the only way the file actually shrinks (briefly locks the
   table; seconds at our size).
3. The 4.9 GB pre-upgrade dump: served its purpose (v1.113.1 landed
   healthy) — **delete it** (or archive it off-box if you want the
   pre-upgrade state preserved; it contains historical spend rows).

### 1d-6 [KEEP] Connection pool

`database_connection_pool_limit: 10`, `database_connection_timeout: 60`
— documented-correct for 1 instance × 1 worker. No change.

### 1d-7 [KEEP] Backup mechanism

`06_backup.sh` (dump + prune + verified-header restore) is sound; with
slimming + retention, dumps shrink from 4.9 GB to MBs. Manual cadence:
before upgrades (as practiced) — noted in docs.

### 1d-8 [KEEP] No PG 17/18 move

Documented rationale (Prisma 5.17.0 predates 17; no support matrix; no
benefit). Future path if ever needed: dump/restore into a fresh volume
via 06_backup.sh, then let `prisma migrate deploy` reconcile.

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 1d-1 | docker-compose.yml image pin |
| 1d-2/3/4 | `02_litellm.sh` general_settings emission |
| 1d-5 | live DB (cleanup job + VACUUM FULL) + backups/ |
| 1d-7 | REFERENCE/INSTALLATION notes (backup cadence, retention) |

Validation: regen config + restart; confirm the scheduled job registers
(startup logs) and the first run deletes backlog; row counts + DB size
before/after VACUUM FULL (evidence: `pg_size_pretty` before/after);
`/metrics` cleanup metrics (`litellm_spend_log_cleanup_runs_total`);
new spend-log rows carry no `model_map_information` (SQL check);
`./scripts/05_validate.sh --skip-codex` full pass.

## 4. Questions for this gate

1. **Retention period** for spend logs: **30d** (recommended — a month
   of request history in the Logs UI), 7d (leaner), 90d (longer
   history), or none (keep everything, no cleanup)?
2. **1d-2/3/4**: apply the slimming + retention + error-log package?
3. **1d-1**: pin `postgres:16.16-alpine3.25` or keep the floating
   `16-alpine` tag?
4. **1d-5**: run the one-time reclaim (backlog delete + VACUUM FULL) and
   delete the 4.9 GB pre-upgrade dump — or archive the dump off-box
   first?

## 5. Gate decisions & implementation record (2026-12-12)

**Decisions (user, per-item):** retention **30d**; slimming + retention +
error-log package applied; image pinned to `postgres:16.16-alpine3.25`;
one-time reclaim run with the pre-upgrade dump deleted.

**Implemented:**

- `docker-compose.yml`: `postgres:16-alpine` → `postgres:16.16-alpine3.25`
  (the versions getter picked it up automatically — the deploy log line
  now prints the full pin).
- `02_litellm.sh` general_settings emission: `disable_error_logs`,
  `disable_pre_routing_error_logs`,
  `spend_logs_metadata_fields: {exclude: [model_map_information]}`,
  `maximum_spend_logs_retention_period: "30d"`,
  `maximum_spend_logs_cleanup_cron: "0 4 * * *"` (04:00 UTC),
  `maximum_health_check_retention_period: "7d"` — with comments stating
  the rationale.
- `REFERENCE.md`: settings-table rows + the config example updated.
- Live box: config regenerated, stack recreated and healthy; the
  cleanup job **registered** (`LiteLLM_ScheduledJobRun`: `spend_log_cleanup`,
  `cron:0 4 * * *`, PENDING for 04:00 UTC).

**Validation evidence (2026-12-12):**

- **One-time reclaim**: batched DELETE of the backlog (143,124 +
  187,690 + 211,673 spend-log rows beyond 30d; 133,403 health-check rows
  beyond 7d) + `VACUUM FULL` on both tables:
  **DB 2628 MB → 485 MB** (−81%); SpendLogs 2477 MB / 634,019 rows →
  439 MB / 91,542 rows; HealthCheckTable 110 MB → 4 MB. The 4.9 GB
  pre-upgrade dump deleted (`backups/` now empty).
- **New-row slimming verified**: a fresh request's log row carries
  2,610 bytes of metadata (was ~11 KB) with `model_map_information`
  absent (`metadata ? 'model_map_information'` = false) — the remaining
  keys (usage_object, cost_breakdown, …) power the UI cost views.
- `./scripts/05_validate.sh --skip-codex` → **168 passed, 0 failed,
  1 warning out of 169** (the known rea BYO-engines note).
- Steady-state projection: ~22K rows/week × ~2.6 KB ≈ 60 MB/month
  before retention; with 30d retention the table plateaus at
  ≈ 130K rows / tens of MB.
