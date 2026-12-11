# Stage 1a — Deployments & values (dossier)

Status: **FOR REVIEW** — gate 1a
Built: 2026-12-11 · branch `opencode-v2` @ `5cb026b` (VERSION 2.1.2)

## Evidence base

- **Live**: `configs/litellm/config.yaml` (generated, gitignored),
  `/v1/model/info` on the running proxy (v1.113.1, up 17h, healthy),
  the cost map inside the running container.
- **Code**: `scripts/02_litellm.sh` (emission), `scripts/helpers/models.sh`
  (catalog), `scripts/03d_pi.sh` (catalog consumer), `scripts/05_validate.sh`
  (checks A0–A5).
- **Huawei official docs** (intl/en-us, all fetched 2026-12-11):
  - Model list (updated 2026-12-10): `support.huaweicloud.com/intl/en-us/model-list-maas/model_list_0001.html`
  - Billing for text generation (updated 2026-12-01): `support.huaweicloud.com/intl/en-us/price-maas/price-maas-0002.html`
  - Bursty traffic handling: `support.huaweicloud.com/intl/en-us/bestpractice-maas/bestpractice_maas_0022.html`
  - OpenAI-compatible APIs: `model-call-maas/model-call-021.html` ·
    Anthropic-compatible APIs: `model-call-maas/model-call-022.html`
  - Managing API keys: `console-functions-maas/maas_0001.html` ·
    Using an endpoint: `console-functions-maas/maas_0004.html`
  - FAQ (RPM vs QPS): `maas_faq/maas_faq_0008.html`
- **LiteLLM docs**: Responses-API bridge (`docs.litellm.ai/docs/response_api`,
  PR #25346), production best practices.

## 1. Current state

12 deployments = 2 models × 3 keys × 2 formats. Same 3 physical keys
(`HUAWEI_MAAS_API_KEY_0/1/2`) on both endpoints.

| model_name | upstream | endpoint | keys | rpm | tpm | model_info |
|---|---|---|---|---|---|---|
| `glm-5.3` ×3 | `huawei_maas/glm-5.3` | OpenAI (`…/openai/v1`) | _0/_1/_2 | 100 | 2,000,000 | none — native cost map |
| `deepseek-v4.1-flash-1017` ×3 | `huawei_maas/deepseek-v4.1-flash-1017` | OpenAI | _0/_1/_2 | 100 | 2,000,000 | none — native cost map |
| `claude-glm-5.3` ×3 | `anthropic/glm-5.3` | Anthropic (`…/anthropic`) | _0/_1/_2 | 100 | 2,000,000 | manual block |
| `claude-deepseek-v4.1-flash-1017` ×3 | `anthropic/deepseek-v4.1-flash-1017` | Anthropic | _0/_1/_2 | 100 | 2,000,000 | manual block |

- **Declared capacity per model**: 6 deployments × (100 RPM / 2M TPM) =
  **600 RPM / 12M TPM**.
- **Key topology**: unsuffixed `HUAWEI_MAAS_API_KEY` has a dual role —
  virtual-key minting in 03a and key-0 pre-flight fallback in 02 (`02:407`).
- **Router**: `usage-based-routing-v2`, `num_retries: 6`, `cooldown_time: 60`,
  `allowed_fails: 1`, `RateLimitErrorAllowedFails: 3`, pre-call checks on.
- **Validation coverage**: A0 catalog consistency, A1 env completeness,
  A2 docker services, A3 health, A4 config, A5 inference smoke test.
  No check asserts specific rpm/tpm values (only off-peak block presence —
  the fragile `grep -A 20` pair, already folded into 4b).

## 2. Verification scorecard (upstream facts)

| Claim | Verdict |
|---|---|
| RPM 100 / TPM 2,000,000 per model | **VERIFIED** (model list, both models identical) |
| "…per **key** per model" (`models.sh` comment) | **REFUTED** — quota is per **primary account** per model |
| All per-token prices (glm 1.4e-6/4.4e-6/2.6e-7 flat; deepseek 3e-7/1.2e-6/6e-9) | **VERIFIED** value-for-value (price sheet + LiteLLM cost map) |
| Off-peak 13:00–00:00 UTC @ 50% (1.5e-7/6e-7/3e-9) | **VERIFIED** (Period 2 = 21:00–07:59 GMT+8; ends 23:59 UTC technically) |
| Context 1M / max output 128K (glm), 384K (deepseek) | **VERIFIED** (model list "Length Limit") |
| Vision: deepseek yes, glm no | **VERIFIED** |
| Reasoning: glm always-on ("cannot be disabled"), deepseek configurable | **VERIFIED** |
| Cache-write cost 0 (writes billed as ordinary input) | **VERIFIED** (billing formula) |
| OpenAI + Anthropic endpoints share quota | **VERIFIED** — and so do all keys: one pool per model per account |

The decisive quote (burst-practice doc, "Application Scope of Rate Limiting"):

> "The rate-limiting quota is calculated independently for **each model
> under the same primary account**. The same model under the same primary
> account **shares a single rate-limiting quota**. **Shunting traffic to the
> same model through multiple access points or sub-accounts cannot bypass
> the model's rate limit**, because the underlying compute resource pool is
> shared."

## 3. Items for decision

### 1a-1 [PROPOSE — central] Correct rpm/tpm to account-scoped reality

**Finding**: the catalog's "per key per model" premise is wrong. Upstream
enforces **one 100 RPM / 2M TPM pool per model per primary account**, shared
across all keys, sub-accounts, and access points. Our 6 deployments per model
declare 600 RPM / 12M TPM — **~6× the real ceiling**. Under load the router
will happily send 6× the ceiling and converge only via upstream 429 storms
(`ModelArts.81101/81114`) + cooldown, instead of honest early rejection.

**Options**:

- **A (recommended)** — keep the 3-key topology, split the pool across all
  6 deployments per model: `rpm: 16`, `tpm: 333333` each (aggregate 96 RPM /
  ~2M TPM ≈ the account pool). Pre-call checks then start skipping
  deployments when the *aggregate* is exhausted → "No deployments available"
  with `retry-after: 60` instead of hammering MaaS. Note: the two formats
  get 48 RPM / ~1M TPM each; a weighted split (e.g. 75/25 toward OpenAI
  format) is possible if you prefer.
- **B** — simplify to 1 key (2 deployments per model, 50 RPM / 1M TPM each).
  Bigger change (env plumbing, uninstall, docs); loses rotation redundancy.
- **C** — keep over-declared values, rely on 429-cooldown. Not recommended:
  misleads the router, the "effective capacity" log, and the docs.

Rides with 1a-2/3/4 regardless of option chosen.

### 1a-2 [PROPOSE] Fix the `models.sh` scoping comment

`models.sh` header: "RPM 100, TPM 2,000,000 per key per model" →
"per account per model (shared across all keys and endpoints — multiple
keys do not multiply quota)". One comment line; prevents the next reader
from re-deriving the wrong model.

### 1a-3 [PROPOSE] Fix the "effective enforced capacity" log in 02

`02_litellm.sh` prints "Effective enforced capacity (per model): 300 RPM,
6M TPM (3 × 100 RPM, 3 × 2M TPM)" — per-key-multiplied and blind to the
Anthropic batch sharing the same pool. Fix to print the account-scoped
truth (100 RPM / 2M TPM per model, split across 6 deployments).

### 1a-4 [PROPOSE] Fix REFERENCE.md load-balancing prose

`REFERENCE.md:343` claims "pooled throughput scales with key count" and
`:359` "Pooled capacity — per-key limits × key count". Both premises are
now known wrong. Rewrite the paragraph to account-scoped pooling (the
routing-strategy re-justification itself is 1b scope; this item is only
the factual premise).

### 1a-5 [QUESTION] Key topology: keep 3 keys or simplify to 1?

The original rationale for 3 keys (throughput multiplication) is refuted.
What 3 keys still buy:

- **Rotation without downtime** (delete = immediate invalidation; new keys
  take a few minutes to become valid — swap one key at a time).
- Possible per-key QPS headroom: a historical observation (CHANGELOG 1.33.0
  era, "MaaS's 4 rps per-key limit") suggests a per-key QPS cap may exist
  even though current docs don't document one — unverified.
- Per-key cost reporting exists in the MaaS console, but is meaningless
  here (all keys serve the same round-robin traffic).

Facts: 30 keys/account allowed; keys are region-locked; no per-key hard
spend caps (budget alerts are account-level only). **Recommendation: keep
3** (zero cost, rotation redundancy) — but the choice is yours.

### 1a-6 [PROPOSE] Align `max_tokens` semantics (catalog ↔ native rows)

Native cost-map rows set `max_tokens` = max output (128K glm / 384K
deepseek); our manual `model_info` sets it = full context (1M). No behavior
impact (`max_output_tokens` governs capping), but the Admin UI shows
inconsistent values across formats. **Catch**: `03d_pi.sh:252` uses the
catalog's `max_tokens` field as Pi's `contextWindow` — so the fix is
two-part: change the catalog field to 128000/384000 (matching native
semantics) **and** repoint 03d's `contextWindow` to `max_input` (1M —
Pi's output stays byte-identical).

### 1a-7 [PROPOSE — low impact] Add `supports_assistant_prefill` for deepseek

The native `huawei_maas/deepseek-v4.1-flash-1017` row carries
`supports_assistant_prefill: true`; our manual Anthropic-side `model_info`
lacks it. Implementation: an `ASSISTANT_PREFILL_MODELS` array in models.sh
+ emit. glm-5.3: native row lacks it → stays absent.

### 1a-8 [PROPOSE] Fix the `use_chat_completions_api` comment (fold-in)

The flag is the documented `/v1/responses` → `/chat/completions` bridge
(LiteLLM PR #25346, exactly for openai_like models with custom api_base).
It is **currently inert** (no Responses-API clients today — Codex, the
future one, is phase 3c) but correct and future-proofing. The adjacent
comment ("no model_info is emitted" / emit docstring) should state the
bridge purpose explicitly. Flag stays; comment fixed.

### 1a-9 [PROPOSE] Pricing-drift detector (fold-in)

`models.sh` must match LiteLLM's `huawei_maas/*` cost-map rows, but nothing
enforces it after install. Proposal: a 05 check comparing catalog values
(input/output/cache-read costs, max_input/max_output, off-peak block)
against the map loaded inside the running container
(`docker compose exec litellm python …`), skip-with-warning when the
container is absent. Alternative: compare via `/v1/model/info` (needs
running proxy + master key). **Decision**: implement now (in 1a) or defer
to 4b (validation-suite review)?

### 1a-10 [KEEP] Verified-correct values — no change

All pricing (value-for-value with the price sheet and cost map), off-peak
schedule, context/output caps, vision flags, reasoning flags,
`cache_creation_cost: 0` (writes billed as ordinary input).

### 1a-11 [KEEP + new facts] Key rotation procedure

Current procedure holds; add these operational facts: new keys take a few
minutes to become valid; deletion invalidates immediately; keys are
region-locked; keys are shown once and unrecoverable; no per-key hard
spend caps (account-level budget alerts: ≤100 budgets, hourly checks).

### 1a-12 [QUESTION — no action proposed] Anthropic endpoint region discrepancy

Huawei's Anthropic-API doc states the endpoint is "only supported in
CN-Hong Kong", yet our ap-southeast-1 Anthropic endpoint works (17h
healthy, serving traffic). Flagged for awareness; worth confirming with
Huawei support if it ever breaks. No config change proposed.

### 1a-13 [KEEP — informational] Operational notes from the docs

- Default `max_completion_tokens`/`max_tokens` is **64K** for both models
  when clients don't set it (not the 128K/384K maximum).
- `frequency_penalty`/`presence_penalty` unsupported on deepseek
  (`drop_params: True` already strips them).
- RPM may be enforced at QPS granularity (RPM/60): bursts under the
  minute total can still 429 (`ModelArts.81101`).
- Keep token-consumption growth ≤20%/minute; TPM-429 storms can trigger a
  follow-on QPS cut (e.g. >20% TPM-limited in 3 min → QPS capped at 60%
  for 5 min). Platform does server-side queuing and may circuit-break
  heavy tenants.
- glm-5.3 thinking is always on ("cannot be disabled"); deepseek thinking
  is configurable (`thinking.type` enabled/disabled).

## 4. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 1a-1 | `models.sh` MODELS values (tpm/rpm fields), regen config via 02 |
| 1a-2 | `models.sh` header comment |
| 1a-3 | `02_litellm.sh` capacity log block |
| 1a-4 | `REFERENCE.md` load-balancing prose + model table note |
| 1a-6 | `models.sh` 4th field (128000/384000), `03d_pi.sh:252` → `max_input`, comment |
| 1a-7 | `models.sh` new array + `02_litellm.sh` emit |
| 1a-8 | `02_litellm.sh` comments (emit docstring + model_info note) |
| 1a-9 | `05_validate.sh` new check (if "implement now") |

Validation: `./scripts/05_validate.sh --skip-codex` (expect 170/0/2 + new
check if 1a-9 lands), 02 dry-run diff of the regenerated config, live
`/v1/model/info` re-inspection, Pi config byte-diff (must be unchanged for
1a-6), restart of the litellm container to apply the new config, and a
post-restart health check. Evidence captured with exact commands and exit
codes at VALIDATE step.

## 5. Questions for this gate

1. **1a-1**: rpm/tpm correction — option A (split pool, recommended), B
   (1-key), C (keep), or a weighted split?
2. **1a-5**: key topology — keep 3 keys (recommended) or simplify to 1?
3. **1a-6/7/8**: apply the three small fixes as proposed?
4. **1a-9**: pricing-drift detector — implement now in 1a (recommended) or
   defer to 4b?
