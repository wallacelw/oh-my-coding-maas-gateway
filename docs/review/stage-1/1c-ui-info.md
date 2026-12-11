# Stage 1c — Admin UI model display (dossier)

Status: **IMPLEMENTED — awaiting evidence gate** (decisions 2026-12-12)
Built: 2026-12-12 · branch `opencode-v2` @ `0951f1f` (VERSION 2.1.2)

## Evidence base

- **Live UI screenshots** (playwright capture, 2026-12-12; analyzed by a
  vision agent): the Models & Endpoints "Deployed Models" table —
  `.slim/deepwork/pre-merge-component-review/ui/ui2_models_*.png`
  (gitignored; the images replicate the authenticated dashboard).
- **Live API**: `/v1/model/info` provider-identity fields per deployment.
- **LiteLLM v1.113.1 source** (tag checkout, `litellm/ui/litellm-dashboard/`)
  + docs: exact component/line citations below.

## 1. What the UI shows today (verified visually)

| model_name | icon shown | provider line | pricing shown |
|---|---|---|---|
| `glm-5.3` | generic **"h"** letter avatar | `huawei_maas/glm-5.3` | IN $1.40 / OUT $4.40 |
| `deepseek-v4.1-flash-1017` | generic **"h"** letter avatar | `huawei_maas/deepseek-v4.1-flas…` | IN $0.30 / OUT $1.20 |
| `claude-glm-5.3` | **Anthropic icon** | `anthropic/glm-5.3` | IN $1.40 / OUT $4.40 |
| `claude-deepseek-v4.1-flash-1017` | **Anthropic icon** | `anthropic/deepseek-v4.1-flash-…` | IN $0.30 / OUT $1.20 |

- **The mislabeling is confirmed**: the two Anthropic-format deployments
  show the Anthropic icon — de facto Anthropic branding for Huawei models.
  The manual `model_info`'s `organization: "Huawei Cloud"` and
  description are **not surfaced** in the table (Raw JSON tab only).
- Pricing displays correctly and consistently across both formats (the
  1a values). No context/limits column, no capability badges, no
  off-peak display in this view.
- The sidebar chrome shows the Huawei logo from `ui_theme_config`
  (renders correctly; attribution confirmed by config, not pixels).
- No "undefined"/"null" artifacts; empty cells render as dashes.

## 2. What the source establishes (v1.113.1)

1. **The icon is driven by the `litellm_params.model` prefix** (or
   `custom_llm_provider`), via `resolveProvider`
   (`modelDataTransformer.ts:34-52`) → `getProviderLogoAndName`
   (`provider_info_helpers.tsx:471`). `model_info.litellm_provider` is
   **never read** for the icon or provider text.
2. **No Huawei icon ships**: `providerLogoMap` has no
   `huawei`/`huawei_maas` entry; unknown providers render a first-letter
   avatar (`Logo.tsx:24-27`) — hence the "h".
3. **`model_info.logo_url` is the supported per-model override**:
   `ProviderLogo` prefers `logoUrl` over the provider lookup
   (`ProviderLogo.tsx:1-15`); `ModelsTableColumns.tsx:73,92` and
   `model_info_view.tsx:639` pass `model_info.logo_url` through.
   `ModelInfo` is Pydantic `extra="allow"` (`types/router.py:304,395`) and
   the `/v2/model/info` merge preserves custom keys
   (`proxy_server.py:17480`) — config-only, works in table + detail view.
4. **`custom_llm_provider` must NOT be used for display**: it rewrites the
   model string (`get_llm_provider_logic.py:196` —
   `huawei_maas/anthropic/...`) and changes routing. Explicitly ruled out.
5. **The provider text label is not config-fixable**: it derives from the
   model prefix; only a custom UI build (adding a Huawei entry to the
   provider map + asset + image rebuild) could change it.
6. **`description`/`organization`** in `model_info` surface only in the
   Raw JSON tab. The UI's "Organization" field binds to
   `litellm_params.organization` — which is sent to the provider as a
   request parameter; repurposing it for display would leak to upstream.
7. **`ui_theme_config` has exactly three fields**: `logo_url`,
   `logo_url_dark` (falls back to `logo_url`), `favicon_url`. Custom
   colors/UI name: unsupported since v1.92 (ignored).

## 3. Operational finding (surfaced during evidence capture)

The Admin UI **forces a change-password gate on first admin login** —
admin-set passwords are flagged "temporary" ("Your password must be
changed before you can use the dashboard"). Every fresh install hits
this. During capture the gate was completed (new strong password; the
`.env` `LITELLM_UI_PASSWORD` record updated to match, per that var's
documented role as the record of the DB-set password).

## 4. Items for decision

### 1c-1 [PROPOSE] `model_info.logo_url` on all 4 deployments

Emit the Huawei logo URL (the same one `ui_theme_config` already uses)
as `model_info.logo_url` on every deployment — the one supported,
config-only lever. Fixes both the Anthropic icon on the `claude-*`
models and the generic "h" on the native ones; all four rows then show
the Huawei mark in the table and detail view. For the OpenAI-format
deployments this adds a minimal `model_info` block containing only
`logo_url` (pricing/limits still come from the native cost map — the
merge preserves custom keys and stamps cost-map fields).

### 1c-2 [PROPOSE] Update the emission comments + docs

02's "no model_info is emitted" comment becomes "no pricing/limits
model_info — only the display `logo_url` override". REFERENCE's
model_info table gains a `logo_url` row; the config example and the
Provider Types prose update.

### 1c-3 [QUESTION] Provider text label — accept or custom build?

The `anthropic/glm-5.3` sub-line (and the detail-view "Provider" text)
cannot be relabeled via config. Options:

- **Accept (recommended)**: the icon fix carries the visual identity;
  the model string is technically accurate (it IS routed via the
  `anthropic/` handler to Huawei's Anthropic endpoint). Document the
  reasoning.
- **Custom UI build**: add a Huawei provider-map entry + logo asset and
  rebuild the LiteLLM image — against this repo's design (pinned
  upstream image, no forks); not recommended.

### 1c-4 [KEEP] `organization`/`description` in model_info

Raw-JSON-only but harmless documentation of provenance. Do NOT move
`organization` to `litellm_params` (it would be sent upstream as a
request parameter).

### 1c-5 [KEEP] `ui_theme_config` as-is

Huawei logo + favicon confirmed rendering. Optional micro-refinement:
add `logo_url_dark` (falls back to `logo_url` today; the red Huawei
mark reads acceptably on dark). No other branding knobs exist in
v1.113.x.

### 1c-6 [PROPOSE] Document the forced change-password gate

INSTALLATION note: on first Admin UI login the dashboard forces a
password change (admin-set passwords are flagged temporary); after
changing it, update the `.env` `LITELLM_UI_PASSWORD` record to match.

### 1c-7 [KEEP] Pricing display

Verified correct and consistent across formats ($1.40/$4.40,
$0.30/$1.20 per million, no unit label shown by the UI itself).

## 5. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 1c-1 | `02_litellm.sh` emission (logo_url for both formats; shared const) |
| 1c-2 | `02_litellm.sh` comments, REFERENCE.md (model_info table, example, prose) |
| 1c-3 | REFERENCE.md note (if "accept") |
| 1c-6 | INSTALLATION.md |

Validation: regen config + restart; re-capture the Models page via
playwright and verify (vision agent) that all 4 rows show the Huawei
logo and no Anthropic icon remains; `/v1/model/info` shows `logo_url`
on all deployments; `./scripts/05_validate.sh --skip-codex` full pass
(the logo-only model_info adds no counted fields — counts unchanged).

## 6. Questions for this gate

1. **1c-1/2**: apply the `logo_url` fix on all 4 deployments (+ comment/
   doc updates)?
2. **1c-3**: accept the prefix-derived provider text (recommended) or
   pursue a custom UI build?
3. **1c-6**: add the change-password-gate note to INSTALLATION?

## 7. Gate decisions & implementation record (2026-12-12)

**Decisions (user, per-item):** 1c-1/2 applied (logo_url on all 4
deployments); 1c-3 accept + document the prefix text; 1c-6 document the
password gate.

**Implemented:**

- `02_litellm.sh`: `HUAWEI_LOGO_URL` const (shared by `ui_theme_config`
  and the per-model override); `model_info.logo_url` emitted on all 4
  deployments — a logo-only block on the OpenAI format (pricing/limits
  still from the native cost map), an added line in the Anthropic
  block; comments updated (the "no model_info" wording replaced with the
  display-override explanation).
- `REFERENCE.md`: config example (both formats), model_info table
  (`logo_url` row), Provider Types prose, and the provider-display note
  (accepted prefix text with the reasoning + dossier pointer).
- `INSTALLATION.md`: the forced change-password gate note (first admin
  login; update the `.env` record after).
- Live box: config regenerated, LiteLLM recreated, healthy (~15 s).

**Validation evidence (2026-12-12):**

- `/v1/model/info`: `logo_url` present on all 4 deployments.
- **Visual verification** (fresh playwright capture, vision-agent
  analysis): all 4 rows display the Huawei logo (red flower +
  "HUAWEI" wordmark); the Anthropic "A" icon is **gone**; no broken
  images; pricing/layout unchanged. The `claude-*` sub-line still reads
  `anthropic/…` — the accepted 1c-3 residual, documented in REFERENCE.
- `./scripts/05_validate.sh --skip-codex` → **168 passed, 0 failed,
  1 warning out of 169** (the logo-only model_info adds no counted
  fields; the known rea BYO-engines warning remains).
- Login with the rotated admin password lands directly on the dashboard
  (the change-password gate is cleared and documented).
