# Stage 1g — LiteLLM version bump (dossier)

Status: **IMPLEMENTED — gate approved; Stage 1 CLOSED at 2.2.0** (2026-12-14)
Built: 2026-12-12 · branch `opencode-v2` @ `66c3171` (VERSION 2.1.2)

## Evidence base

- **v1.113.2 release notes** (GitHub, fetched 2026-12-12): "2 PRs. 1
  fixed. **No action needed to upgrade.**" The single change: Fireworks
  router spend logs now show the served model instead of `auto`, and the
  cost Fireworks reports. Irrelevant to this deployment (no Fireworks
  models) — a clean patch.
- **Pin surface** (grep): `docker-compose.yml:16` is the only functional
  reference; `versions.sh:53` is a comment example; `REFERENCE.md:232`
  is a historical note ("v1.113.1 moved the real entrypoint" — stays
  accurate). The deploy log line reads the pin via the versions getter
  (automatic).
- **Upgrade mechanics** (established in prior phases): `02_litellm.sh`
  recreates the container on image change and waits through prisma
  migrations on the existing volume; the **pricing-drift detector**
  (1a) automatically compares the NEW image's cost map against
  `models.sh` during validation — every upgrade re-proves the catalog.

## 2. Items for decision

### 1g-1 [PROPOSE] Bump v1.113.1 → v1.113.2

A no-action-needed patch with one provider fix we don't use. Staying on
v1.113.1 gains nothing; the repo's philosophy is exact pins that move
deliberately. The bump: compose pin → `02` (pull + recreate + health
wait) → full validation including the drift detector against the new
image's cost map.

### 1g-2 [KEEP] Upgrade procedure unchanged

02's recreate-and-wait handles it; no other files change.

## 3. Implementation & validation plan

| Item | Touches |
|---|---|
| 1g-1 | docker-compose.yml image pin |

Validation: `02` run (image pull, container recreation, health);
deploy log line shows v1.113.2; `./scripts/05_validate.sh --skip-codex`
full pass — including "Pricing drift: catalog matches the container cost
map" against the new image; live smoke request.

## 4. Questions for this gate

1. **1g-1**: approve the v1.113.2 bump?
2. **Stage close**: with 1g approved, Stage 1 closes — per the plan's
   git policy that means the stage-closing version bump + CHANGELOG
   entry covering 1a–1g. Proposed: **2.1.2 → 2.2.0** (MINOR — the stage
   added features: drift detector, DB lifecycle controls, hardening
   bundle, single-key topology). Approve, or prefer PATCH?

## 5. Gate decisions & implementation record (2026-12-14)

**Decisions (user):** bump approved; Stage 1 closed at **2.2.0** (MINOR).

**Implemented:** `docker-compose.yml` image pin →
`ghcr.io/berriai/litellm:v1.113.2`; `02` run (image pull, container
recreation, healthy in ~15 s).

**Validation evidence (2026-12-14):**

- Running image: `ghcr.io/berriai/litellm:v1.113.2 Up (healthy)`;
  deploy log line reads "LiteLLM v1.113.2" (versions getter, automatic).
- `./scripts/05_validate.sh --skip-codex` → **169 passed, 0 failed,
  1 warning out of 170** — including "Pricing drift: catalog matches
  the container cost map (2 models)" **against the new image's cost
  map** (the 1a upgrade safety net performing its designed job).
- Live smoke request: HTTP 200 in 1.2 s.
