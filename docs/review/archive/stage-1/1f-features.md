# Stage 1f — LiteLLM features to explore (dossier)

Status: **IMPLEMENTED — awaiting evidence gate** (decisions 2026-12-12)
Built: 2026-12-12 · branch `opencode-v2` @ `6193d4b` (VERSION 2.1.2)

## Evidence base

- **LiteLLM docs + v1.113.1 wheel source** (research report 2026-12-12):
  prod.md checklist, alerting.md (all alert types, digest mode),
  configs.md, rust-migration + the Rust blog, model-deprecations,
  redis_requirements; source: `constants.py`, `proxy_server.py`,
  `login_throttle.py`, `slack_alerting.py`, `model_deprecation.py`.
- **Our config** (as of 1a–1e): timeouts, drop_params, prometheus,
  background health checks, error logs out of DB, 30d retention, no
  Redis (deliberate), simple-shuffle, localhost-bound.

## 1. What the research established

1. **Alerting** (Slack/webhook): fully functional without Redis at 1
   worker ("a lone pod always alerts"); default-on types include LLM
   exceptions, slow/hanging requests, budget crossings, spend reports,
   DB exceptions, outage and cooldown alerts. Digest mode groups noisy
   types. Alerts include message content unless
   `redact_messages_in_exceptions: true`. Performance alerts
   (spend/traffic/error/latency spikes) are already auto-on with
   Postgres — Admin UI only, no config.
2. **`trusted_proxy_ranges: []`** is the documented value for direct
   connections: it activates the per-source failed-login limiter
   (stronger than the per-username-only fallback) and silences the
   startup warning. Do NOT set it to `["127.0.0.1/32"]` (that would
   treat localhost as a proxy and trust `X-Forwarded-For`).
3. **The Rust `/v1/messages` fast-path** (`LITELLM_RUST_FIRST=1`):
   exists in v1.113.x, ~25× less CPU on `/v1/messages` — but admission
   requires the model group to be "on Anthropic, Azure AI, Bedrock,
   Bedrock Mantle or Vertex AI", and it serves only `/v1/messages`.
   Our traffic is overwhelmingly `/chat/completions` (not served by
   Rust), and our `anthropic/`-prefixed deployments are custom
   Huawei endpoints — the admission semantics for them are ambiguous
   (provider string says "anthropic"; the endpoint is not). Zero value
   + admission ambiguity = do not enable.
4. **`proxy_batch_write_at`**: default 10 s; batching exists for
   high-volume write hot spots; graceful shutdown flushes the buffer
   (only hard crashes lose ≤ the interval). At ~3K requests/day the
   default is already more than adequate.
5. **`/model/deprecations`**: reads cost-map `deprecation_date` +
   `model_info` overrides. `huawei_maas` rows carry no catalog dates →
   the report is empty by default; useful only with manual
   `model_info.deprecation_date` annotations.
6. **prod.md gap scan** (what we lack): `trusted_proxy_ranges`,
   alerting, `json_logs: true`, `LITELLM_LOG=ERROR`,
   `LITELLM_MODE=PRODUCTION` (disables in-process `load_dotenv`).
   Everything else on the checklist is already done (timeouts, salt,
   pins, pool, error logs, retention, no-Redis flag).

## 2. Items for decision

### 1f-1 [QUESTION] Spend/health alerting via Slack

High value, low risk, no Redis needed. **Requires a Slack webhook URL
from you** (or any webhook via `ALERTING_WEBHOOK_URL`). Proposed
minimal config:

```yaml
general_settings:
  alerting: ["slack"]
  alerting_threshold: 300          # slow/hang threshold (s)
  spend_report_frequency: "7d"
  alert_types: [llm_exceptions, llm_requests_hanging, budget_alerts,
                spend_reports, db_exceptions, outage_alerts,
                cooldown_deployment]
  alert_type_config:
    llm_too_slow: {digest: true, digest_interval: 3600}
litellm_settings:
  redact_messages_in_exceptions: true   # alerts would include content otherwise
```

`SLACK_WEBHOOK_URL` goes in `.env` (env_file injects it). Decisions
needed: the webhook URL (or "skip alerting"), and whether the
proposed alert-type allowlist matches what you want.

### 1f-2 [PROPOSE] `trusted_proxy_ranges: []`

The documented direct-connection value: activates the per-source
failed-login limiter on the Admin UI and silences the startup warning.
Risk-free for a localhost-bound deployment.

### 1f-3 [PROPOSE] Production-logging bundle

- `litellm_settings.json_logs: true` — structured container logs.
- `LITELLM_LOG: "ERROR"` (compose env) — cuts per-request INFO noise.
- `LITELLM_MODE: "PRODUCTION"` (compose env) — disables in-process
  `load_dotenv()` (a stray local `.env` can't inject credentials).

All three are prod.md recommendations, risk-free.

### 1f-4 [PROPOSE] Do NOT enable the Rust `/v1/messages` fast-path

Zero value for our traffic shape (`/chat/completions` is not served by
Rust) + admission ambiguity for our custom `anthropic/`-prefixed
deployments + experimental status. Document the reasoning.

### 1f-5 [PROPOSE] Skip `proxy_batch_write_at`

Default 10 s is fine at ~3K/day; graceful shutdown flushes. No change.

### 1f-6 [PROPOSE] Skip `/model/deprecations` as a validation check

Empty by default for `huawei_maas` models (no catalog dates). Note it
in REFERENCE as available with manual `model_info.deprecation_date`
annotations.

### 1f-7 [KEEP] Already-landed / auto-on

`LITELLM_DISABLE_NO_REDIS_WARNING` (1e), performance alerts (auto with
Postgres, Admin UI), timeouts/salt/pins/pool/error-logs/retention
(1a–1d).

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 1f-1 | `02_litellm.sh` (alerting block), `.env` + `.env.template` (webhook), REFERENCE |
| 1f-2 | `02_litellm.sh` (general_settings), 05 (one presence check) |
| 1f-3 | `02_litellm.sh` (json_logs), docker-compose.yml (2 env vars) |
| 1f-4/5/6 | REFERENCE notes only |

Validation: regen + restart; startup warning gone (trusted_proxy_ranges);
alert test via the Admin UI "Test Alerts" or a forced budget event;
logs come out as JSON with ERROR level; `./scripts/05_validate.sh
--skip-codex` full pass.

## 4. Questions for this gate

1. **1f-1**: enable alerting? If yes — provide the Slack webhook URL
   (or say which webhook target to use), and confirm/adjust the
   alert-type allowlist.
2. **1f-2/3**: apply the hardening bundle (`trusted_proxy_ranges: []`
   + json_logs + LITELLM_LOG=ERROR + LITELLM_MODE=PRODUCTION)?
3. **1f-4/5/6**: confirm the three skips (Rust fast-path, batch writes,
   deprecations check)?

## 5. Gate decisions & implementation record (2026-12-12)

**Decisions (user, per-item):** alerting **skipped** (how-to-add-later
documented); hardening bundle applied; all three skips confirmed.

**Implemented:**

- `02_litellm.sh`: `trusted_proxy_ranges: []` (general_settings, with
  the do-not-use-127.0.0.1/32 rationale) and `json_logs: true`
  (litellm_settings).
- `docker-compose.yml`: `LITELLM_LOG: "ERROR"` and
  `LITELLM_MODE: "PRODUCTION"` in the litellm environment.
- `05_validate.sh`: new check — "Security: trusted_proxy_ranges [] set
  (per-source login limiter active)" (pass/warn).
- `REFERENCE.md`: settings-table rows + a "Deliberately not enabled"
  section documenting the response-caching, Rust fast-path,
  `proxy_batch_write_at`, `/model/deprecations`, and alerting decisions
  (the alerting entry is a how-to-add-later recipe).
- Live box: config regenerated, stack recreated and healthy; container
  logs now emit structured JSON.

**Validation evidence (2026-12-12):**

- Live config carries `trusted_proxy_ranges: []` and a single
  `json_logs: true` (a transient duplicate-line emission bug was caught
  by the config diff and fixed before commit).
- `./scripts/05_validate.sh --skip-codex` → **169 passed, 0 failed,
  1 warning out of 170** (the new trusted_proxy_ranges check passes;
  the known rea BYO-engines warning remains).
- Container logs render as JSON (`json_logs` active); the
  trusted_proxy_ranges startup warning is gone.
