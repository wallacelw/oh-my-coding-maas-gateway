# Stage 1a — Deployments & values (dossier)

Status: **IMPLEMENTED — awaiting evidence gate** (decisions 2026-12-12)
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

## 2b. Empirical verification (live experiment, 2026-12-11 ~14:35–14:55 UTC)

The user requested active verification before gating. Experiment design:
direct-to-Huawei (bypassing LiteLLM — the router's retries/cooldowns would
contaminate measurement), on the **deepseek-v4.1-flash-1017 pool** (this
session itself runs on glm-5.3 through the same keys — testing glm would
have self-DoS'd the session; pools are per model), tiny payloads (~30
tokens, so RPM binds and TPM never does), 3 keys verified genuinely
distinct by md5 fingerprint (and: the unsuffixed `HUAWEI_MAAS_API_KEY` =
key_0, same fingerprint). ~500 requests total, ≈ $0.01.

### Main burst — 3 keys × 110 requests, interleaved, 4 concurrent per key (~54 s)

**Result: 163 × 200, 167 × 429. Per-key hypothesis refuted empirically.**

| Evidence | Per-key prediction | Observed |
|---|---|---|
| Successes per key | ~100+ each (each key under its own 100/min) | **48 / 67 / 48** |
| Total successes | ~330 | **163** |
| First 429 | not before global ~300 | **global request #1** (12 concurrent at t=0; per-key 4/s would have allowed all 12) |
| Sustained success rate | up to 12/s (3 × 4/s) | **~3/s ≈ the account-wide 4/s QPS cap** |

The 429 bodies name the limits explicitly — two distinct layers:

- **134 × `"The rate limit 4 per second has been exceeded"`** (ModelArts.81101)
- **33 × `"The rate limit 100 per minute has been exceeded"`** (ModelArts.81101)

### New facts the experiment surfaced

1. **A separate 4 QPS burst cap** (account-wide) — not RPM/60 (≈1.67/s) as
   the FAQ suggested. The historical CHANGELOG note ("MaaS's 4 rps per-key
   limit", 1.33.0 era) was this same limit, mis-scoped as per-key.
2. **Stability protection (ModelArts.81111)** — after sustained 429
   storms, the platform throttles hard (~1/s observed) and **sticky**
   (10+ minutes, beyond the docs' 5-minute example). It is account-wide
   across keys AND endpoints: a light probe during protection showed
   openai/key_1 and anthropic/key_2 throttled identically (1 of 8
   succeeded). This is the strongest empirical confirmation of
   endpoint-pool sharing, on top of the docs' "multiple access points"
   clause.
3. **Anthropic endpoint strictness**: requires block-array content
   (`[{"type":"text","text":…}]`); string content → `ModelArts.81001` 400.
   LiteLLM/Claude Code already send arrays, so the gateway is unaffected —
   noted as a debugging trap (a malformed request produced "Failed to
   format request body" even when the actual defect was in a header).
4. **TPM scope not tested empirically** (a 2M-token/minute test costs
   ~$0.60+ and hammers the account); the docs scope RPM and TPM identically
   (per account per model), and the RPM half is now verified.

### Verdict

**Per-account, shared across all keys and both endpoints — confirmed
empirically, matching the docs.** The declared 600 RPM / 12M TPM per model
is ~6× the real 100 RPM / 2M TPM ceiling, with a 4 QPS burst cap and
stability protection on top. The over-declared values don't just mislead
the router — under load they invite 429 storms that trigger 81111
protection, which then throttles the whole model pool account-wide.

*Test harness retained at `/tmp/opencode/ratelimit_test/` (ephemeral);
raw results in `results.tsv` there.*

## 3. Items for decision

### 1a-1 [PROPOSE — central] Correct rpm/tpm to account-scoped reality

**Finding**: the catalog's "per key per model" premise is wrong — now
**confirmed empirically** (§2b), not just by docs. Upstream enforces **one
100 RPM / 2M TPM pool per model per primary account**, shared across all
keys, sub-accounts, and access points, plus a **4 QPS burst cap** and
**stability protection (81111)** that engages on 429 storms. Our 6
deployments per model declare 600 RPM / 12M TPM — **~6× the real ceiling**.
Under load the router will happily send 6× the ceiling and converge only
via upstream 429 storms + 81111 protection, instead of honest early
rejection.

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

The original rationale for 3 keys (throughput multiplication) is refuted —
empirically now, not just by docs: the burst showed every key drawing from
the same 4 QPS / 100 RPM pool (§2b). What 3 keys still buy:

- **Rotation without downtime** (delete = immediate invalidation; new keys
  take a few minutes to become valid — swap one key at a time).
- Nothing else measurable: the historical "4 rps per-key" observation was
  the account-wide QPS cap mis-scoped; per-key cost reporting is
  meaningless when all keys serve the same round-robin traffic.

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

### 1a-13 [KEEP — informational] Operational notes from the docs + experiment

- Default `max_completion_tokens`/`max_tokens` is **64K** for both models
  when clients don't set it (not the 128K/384K maximum).
- `frequency_penalty`/`presence_penalty` unsupported on deepseek
  (`drop_params: True` already strips them).
- **Burst cap: 4 QPS per account per model** (empirically observed,
  `ModelArts.81101` "rate limit 4 per second") — bursts above ~4
  concurrent requests to one model 429 even when far under the minute
  total. LiteLLM's `RateLimitErrorAllowedFails: 3` + `cooldown_time: 60`
  absorb these; the per-deployment `rpm` field cannot express a QPS cap.
- **Stability protection (`ModelArts.81111`)**: sustained 429 storms
  trigger a hard account-wide throttle (~1/s observed) that outlasts the
  storm (10+ min observed) — the practical argument against over-declaring
  capacity: over-declaration invites the storms that trigger it.
- Keep token-consumption growth ≤20%/minute (docs guidance).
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

## 6. Gate decisions & implementation record (2026-12-12)

**Decisions (user, per-item):**

- **1a-1**: Simplify to **one API key total** → 2 deployments per model
  (one per format), each declaring the **full account pool** (100 RPM /
  2M TPM), with documentation explaining the shared-pool semantics.
  Rationale: simultaneous max use of both formats is unusual — a
  deliberate, documented 2× worst-case over-declaration.
- **1a-5**: Simplify to 1 key — multi-key machinery removed entirely.
- **1a-6/7/8**: all three small fixes applied.
- **1a-9**: drift detector implemented now (in 1a).
- Router retry/cooldown parameter re-tuning deferred to **1b** (user
  confirmed); strategy stays `usage-based-routing-v2` — its per-minute
  TPM accounting is what enforces the honest ceiling.

**Implemented:**

- `models.sh`: account-scoped limits comment (empirically verified);
  `max_tokens` field → max-output semantics (128000/384000);
  `ASSISTANT_PREFILL_MODELS` array + catalog validation.
- `02_litellm.sh`: single-key emission (`os.environ/HUAWEI_MAAS_API_KEY`);
  KEY_COUNT machinery removed; capacity log states the account-scoped pool
  and the shared-deployment semantics; `supports_assistant_prefill` emit;
  bridge-flag comment fixed (Responses-API bridge, inert until Codex);
  single-key pre-flight; stale multi-key router comments updated (values
  untouched — 1b decides them).
- `03d_pi.sh`: `contextWindow` sourced from `max_input`.
- `01_env.sh`: multi-key prompt/collection/write machinery removed; legacy
  vars dropped from `.env` on rewrite.
- `05_validate.sh`: count math for the 4-deployment topology; legacy-var
  check; **pricing-drift detector** (models.sh vs the running container's
  `huawei_maas` cost map — costs, limits, off-peak block; warned-skip when
  the container is down).
- `.env.template`, REFERENCE.md, INSTALLATION.md, SKILL.md: single-key
  reality, shared-pool documentation, key-rotation procedure (replaces the
  add-key procedure), `max_tokens` semantics, model_info table.
- Live box: `.env` cleaned (legacy `_0/_1/_2` + `COUNT` removed; backup at
  `/tmp/opencode/env.backup.pre-1a`), config regenerated (113 lines, was
  173), litellm recreated and healthy (~15 s).

**Validation evidence (2026-12-12):**

- `./scripts/05_validate.sh --skip-codex` → **169 passed, 0 failed,
  1 warning out of 170** (the warning is the known rea BYO-engines note).
  New checks passing: "No legacy multi-key vars in .env", "Deployment
  count: 4 (2 models × 2 formats)", "Native huawei_maas upstreams: 2",
  "Pricing drift: catalog matches the container cost map (2 models)".
- Drift detector negative test: injected fake drift (glm input 1.4e-6 →
  1.5e-6) → the check FAILS naming the exact field and both values;
  reverted → passes.
- Live `/v1/model/info`: 4 deployments; `max_tokens` = max output on all
  four (format-consistent); `supports_assistant_prefill: true` on both
  deepseek deployments; single key on every deployment.
- Pi: `03d_pi.sh` re-run → `~/.pi/agent/models.json` **byte-identical**
  (contextWindow 1M preserved via `max_input`).
