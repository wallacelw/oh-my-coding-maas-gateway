# Stage 2a — Prometheus (dossier)

Status: **IMPLEMENTED — awaiting evidence gate** (decisions 2026-12-14)
Built: 2026-12-14 · branch `opencode-v2` @ `eab90da` (VERSION 2.2.0)

## Evidence base

- **Live** (2026-12-14): both scrape targets up (`litellm: 1`,
  `prometheus: 1`); TSDB 415 MB / ~2,562 series at 30d retention, 15 s
  interval; config = two jobs (litellm `/metrics`, self) + 15 s
  global intervals; `--web.enable-lifecycle` present; retention via
  `PROMETHEUS_RETENTION` (30d).
- **v3.17.0 release notes** (GitHub, fetched 2026-12-14).

## 1. What the v3.17.0 changelog establishes

**Three security fixes** — the bump justification on its own:

- [SECURITY] Build: Go bumped to 1.26.10 (CVE-2026-111943)
- [SECURITY] `golang.org/x/net` → v0.62.0 (CVE-2026-78661,
  CVE-2026-97045)
- [SECURITY] UI: open-redirect fix in the `/graph` compatibility
  redirect (`..` segments in the query string resolved into the
  redirect target)

Features (Kubernetes SD, Remote-Write 2.0, OTLP, PromQL bitwise ops,
Unicode names, recording-rule metadata) are unused by this deployment;
the [CHANGE] entries (OTLP deprecation, PromQL `info` function,
relabel validation, rules label stripping) do not touch our config. A
clean security bump with no config impact.

## 2. Items for decision

### 2a-1 [PROPOSE] Bump v3.16.0 → v3.17.0

Three security fixes; no config impact; the repo's exact-pin philosophy
moves it deliberately. The TSDB volume persists across the image
change (same major line).

### 2a-2 [QUESTION] Recording rules — none today

The dashboard queries raw LiteLLM metrics directly; at ~3K
requests/day the query cost is trivial. Options:

- **Defer the design to 2b** (recommended): the dashboard audit
  decides which panel queries are worth precomputing — rules and
  panels are two sides of one design.
- None at all (keep the current raw-query dashboard).
- A minimal set now (per-model request rate, error ratio, p95
  latency) — speculative before 2b's panel inventory.

### 2a-3 [KEEP] Scrape configuration

15 s scrape/evaluation, two jobs (litellm + self), both targets up.
`/metrics` is unauthenticated but the whole stack is localhost-bound
(`BIND_ADDRESS=127.0.0.1`) — documented and consistent.

### 2a-4 [KEEP] Retention 30d

TSDB is 415 MB / ~2,562 series — 30d is sensible; 90d would be
~1.2 GB (still modest, if you ever want longer trend history — noted,
no change proposed).

### 2a-5 [PROPOSE] Remove `--web.enable-lifecycle`

Nothing in the pipeline uses `/-/reload` (grep-verified); the flag
also enables `/-/quit` — a shutdown trigger on the unauthenticated
localhost port. `docker compose restart` is the reload path. Free
attack-surface reduction.

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 2a-1 | docker-compose.yml image pin |
| 2a-5 | docker-compose.yml command list |
| 2a-2 | (if designed now) configs/prometheus/ — else 2b |

Validation: `docker compose up -d` (image pull + recreate; TSDB volume
persists); both scrape targets up; TSDB head stats unchanged;
`./scripts/05_validate.sh --skip-codex` full pass (section C covers
Prometheus); a sample query through the API (`/api/v1/query`).

## 4. Questions for this gate

1. **2a-1**: approve the v3.17.0 bump?
2. **2a-5**: remove `--web.enable-lifecycle`?
3. **2a-2**: recording rules — defer the design to 2b (recommended),
   none, or a minimal set now?

## 5. Gate decisions & implementation record (2026-12-14)

**Decisions (user):** approved all — v3.17.0 bump, lifecycle-flag
removal, recording rules deferred to 2b.

**Implemented:** `docker-compose.yml` — image pin
`prom/prometheus:v3.16.0` → `v3.17.0`; `--web.enable-lifecycle`
removed from the command list.

**Validation evidence (2026-12-14):**

- Running image `prom/prometheus:v3.17.0 Up (healthy)`; both scrape
  targets up (`litellm: 1`, `prometheus: 1`); TSDB volume preserved
  (2,760 series in the head).
- The lifecycle endpoint is gone: `POST /-/reload` → **HTTP 403**
  (previously it reloaded).
- `./scripts/05_validate.sh --skip-codex` → **169 passed, 0 failed,
  1 warning out of 170** (the known rea BYO-engines note).
