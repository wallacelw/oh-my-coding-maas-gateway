# Stage 3a — opencode + slim (dossier)

Status: **IMPLEMENTED + defaults research complete — awaiting evidence gate** (decisions 2026-12-15)
Built: 2026-12-15 · branch `opencode-v2` @ `61ced71` (VERSION 2.3.0)

## Evidence base

- **Live**: opencode 2.5.1 (current with upstream); slim 3.0.8
  installed (3.0.9 latest — the born-stale pin); the live configs
  (opencode.json: model LiteLLM/glm-5.3, agents explore+general, mcp
  drawio+rea, websearch tinyfish; slim config: Observer enabled with
  deepseek, `image_routing` unset).
- **Research** (npm tarballs 3.0.8/3.0.9 md5-verified against the
  running plugin, the slim GitHub releases/issues, the opencode
  changelog + embedded 2.5.1 source, an isolated 2.5.1 test server —
  reports 2026-12-15).

## 1. What the research established

1. **The image-400 root cause (code-level, deep-dive)**: the naive
   fix would have been a no-op — `image_routing` omitted with
   Observer enabled **already resolves to `"auto"`**
   (`resolveImageRouting`, `plugin-3x21gfn2.js:1388`). The
   interception was armed; it was **short-circuited by the capability
   gate** (`processImageAttachments`, `index.js:3160-3165`: images
   stay inline when the host reports the model accepts them).
   **opencode 2.5.1's schema default for a modality-undeclared model
   is `capabilities.input: ["text","image"]`** — our glm-5.3 declares
   no `modalities`, so the host reports it vision-capable (verified
   live via `GET /api/model`), slim faithfully keeps the image
   inline, and Huawei correctly 400s. **The fix is host-side**:
   declare `modalities: {input: ["text"], output: ["text"]}` on
   glm-5.3 (empirically verified on an isolated 2.5.1 server to flip
   the capability to `['text']` → slim intercepts → saves to
   `.opencode/images/<session>/` → delegates to @observer). Second
   missing piece: **`experimental.subagent_depth: 2`** — required on
   v2 for advisory subagents (explorer/oracle/designer/councillors)
   to delegate to @observer at all (README l.653). Secondary
   limitation (documented): the auto save-and-route covers pasted
   inline-byte images (PNG/JPEG/GIF/WebP) only — uri-referenced
   files, PDFs, and tool-produced media stay inline even after the
   fix.
2. **slim 3.0.9 stability on opencode 2.5.1 (deep-dive)**: a
   supported, stable combination — no 2.5.x-specific issues in the
   tracker; the image-routing code is **byte-identical** between
   3.0.8/3.0.9 (the bump changes nothing about routing); floor
   ≥2.4.3 satisfied; `install --no-tui` unchanged; 3.0.9 is the
   stable channel (the beta tag is stale). One breaking change
   (#1974): custom council **synthesis** prompts preserved verbatim
   — scoped to the `council` agent only; our config defines seat
   prompts (alpha/beta/gamma), which never received the report
   injection, and no synthesis override → **not applicable** (§7).
   Watch-items: a rare plugin-init wedge (#1991, environmental,
   version-independent; §7 playbook) and a plugin-API version skew
   (host ships `@opencode-ai/plugin@1.17.13`, slim declares 1.18.32
   — byte-identical shim, no risk; §7 future-bump checklist).
3. **The `lsp: true` re-add is intentional and functional** — the v2
   schema: "Enable built-in language servers or configure server
   overrides"; slim PR #422 deliberately enables them. The template
   now sets `lsp: true` explicitly (ends the rewrite churn, keeps the
   feature — the earlier `lsp: false` proposal would have disabled
   it; caught in careful analysis). **Implemented** (`61ced71`).
4. **Unadopted v2 features, assessed**: Code Mode already implicitly
   adopted (MCP via `execute`); automations default-on and in active
   use; worktrees dormant; SDK skipped;
   `compatibility.cacheFormat: "anthropic"` N/A for our glm/deepseek
   models (noted for 3b); native compaction **not applicable**
   (OpenAI-Responses support only — unusable through LiteLLM; §6);
   the exact-version plugin pin correctly avoids auto-drift.
5. **Websearch**: the `"random"` failover provider exists; user
   decision: **keep `tinyfish`** (zero-key, working).

## 2. Items for decision

### 3a-1 [PROPOSE] slim 3.0.8 → 3.0.9

Stability-verified on 2.5.1 (above): unrelated fixes (cache-monitor
re-arm, non-Bun host robustness, sidebar colors, skill autoinvoke
control, MCP-name warnings); the Council-prompt change is the one
behavioral delta (watch-item). Watch: #1991 and the plugin-API skew
on future host bumps.

### 3a-2 [PROPOSE — revised] The image-400 fix: host-side capability
declaration

The real fix (replacing the naive `image_routing` proposal, which was
already the effective mode):

- `modalities: {input: ["text"], output: ["text"]}` on **glm-5.3**
  (both providers) — makes opencode's capability report honest, so
  slim's armed interception actually fires: pasted images save to
  `.opencode/images/<session>/` and delegate to @observer (deepseek,
  genuinely vision-capable — its modalities stay `[text, image]`).
- `experimental.subagent_depth: 2` — advisory subagents can reach
  @observer.
- `image_routing: "auto"` set explicitly in the slim config for
  self-documentation (behaviorally identical to today's omission).

### 3a-3 [PROPOSE — implemented] `"lsp": true` explicit

Implemented in `61ced71` (see §1.3).

### 3a-4 [PROPOSE — implemented] The small-fixes bundle

REFERENCE wording (v2 language servers, verified semantics) +
SKILL.md standalone clarification. Implemented in `61ced71`.

### 3a-5 [KEEP] Websearch: tinyfish (user decision)

### 3a-6 [KEEP] The assessed features

Code Mode (adopted), automations (in use), worktrees (dormant),
exact-version plugin pin, the agents/permissions/mcp structure.

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 3a-1 | versions.sh SLIM_VERSION, template $schema + plugin pin, 03a re-run |
| 3a-2 | opencode template (modalities ×2 + experimental), slim template (image_routing), 03a re-run |

Validation: 03a re-run (slim 3.0.9 installs; configs land); live
verification — `GET /api/model` reports glm `['text']` and deepseek
`['text','image']`; the config carries subagent_depth 2; slim
doctor clean; `./scripts/05_validate.sh --skip-codex` full pass.

## 4. Questions for this gate

1. **3a-1**: approve the slim 3.0.9 bump (stability-verified; the
   Council watch-item and #1991/plugin-skew noted)?
2. **3a-2**: apply the host-side image fix (glm modalities +
   subagent_depth + explicit image_routing)?

## 5. Gate decisions & implementation record (2026-12-15)

**Decisions (user):** slim 3.0.9 approved; the host-side image fix
approved; websearch stays tinyfish; the lsp/wording/SKILL bundle
already applied (`61ced71`).

**Implemented:**

- `03a_opencode.sh`: SLIM_VERSION 3.0.8 → **3.0.9**; the slim
  template `$schema` bumped; `image_routing: "auto"` set explicitly.
- `opencode.json.template`: `modalities: {input: ["text"], output:
  ["text"]}` on glm-5.3 (both providers); `experimental:
  {subagent_depth: 2}`.
- **Config debt surfaced by the 3.0.9 doctor and cleaned**: the
  retired `backgroundJobs.maxSessionsPerAgent` key removed; the
  legacy-shape `explorer.mcps: []` entries removed (3.0.9 ignores
  them — its intended default `[context7, gh_grep]` now applies to
  the explorer agent; verified in `DEFAULT_AGENT_MCPS`). The doctor
  runs clean post-fix.
- **backgroundJobs review (gate question, 2026-12-15)**: removal
  verified correct and complete. The managed lifecycle (slim's own
  background-job session pool: per-agent caps, wall-clock timeouts,
  wake policies, pruning) was retired with the v2-native rework —
  `maxSessionsPerAgent` is on `REMOVED_MANAGED_KEYS` and
  schema-invalid (`"not": {}`) **already in 3.0.8** (the key was
  dead the whole 3.0.8 pin; the 3.0.9 doctor only made it visible).
  The block's only valid key is `mode` ("native" default | "off"),
  and omission = `"native"` = the desired behavior — so **no
  `backgroundJobs` block at all** is the correct default-first end
  state (adding `mode: "native"` explicitly would be redundant).
  Default workflow (verified): OpenCode owns the child Job
  lifecycle natively; slim adds `task_status` / `task_cancel` /
  `task_reply` / `task_report` + per-session preset routing — the
  exact mode this review session runs in.
- Live: plugin @3.0.9 active; the live configs carry every change
  (glm modalities, subagent_depth 2, lsp true, image_routing auto).

**Validation evidence (2026-12-15):**

- `slim doctor` clean (no warnings post config-debt cleanup);
  `[user]` and `[preset]` both ✓.
- Live config verification: plugin `oh-my-opencode-slim@3.0.9`;
  glm-5.3 `modalities.input: ["text"]` (both providers);
  `experimental.subagent_depth: 2`; `lsp: true`; `image_routing:
  "auto"`.
- The capability flip (glm → `['text']`) was empirically proven on
  an isolated 2.5.1 server with exactly this config change (the
  deep-dive's test matrix); the running session predates the change
  — new sessions load the new config.
- `./scripts/05_validate.sh --skip-codex` → **168 passed, 0 failed,
  2 warnings out of 170** (the known rea BYO note + a transient
  health-probe 81111 — the 2b-documented pattern).

## 6. Defaults research (pre-gate exploration, 2026-12-15)

User directive: **default-first — keep it as default as possible,
avoid over-customization; research only, no config changes.**
Verdict: **every default is already right for this deployment** — no
documented default-caused problem anywhere, and two changes would be
actively harmful: `compaction.type: "native"` (OpenAI-Responses
support only — unusable through LiteLLM) and `update: "auto"`
(breaks the version pin).

| Feature | Default | Verdict |
|---|---|---|
| `warming` | off | **KEEP OFF** — docs: "enable warming only when its provider-side benefit is worth the added usage"; active coding traffic already keeps the cache warm (~90% hit); without a `cache.ttl` warming fires up to 7 transient requests per 30-min idle window |
| `compaction` | auto:true, summary, keep.tokens 15000, buffer "15%" (≥16k), background:true | **KEEP** — summary is the only type that works through LiteLLM; native is OpenAI-Responses-only |
| `experimental.todo` | false | **KEEP** — experimental ("may change, break, or be removed in any release"); no documented need |
| slim `autoinvoke_skills` | unset → all bundled skills advertised (host default) | **KEEP UNSET** — ~11 well-described bundled skills; a `["*","!name"]` filter is the documented minimal fix only if a skill mis-routes |
| slim `freshForIndependentWork` | false | **KEEP** — pure tool-description hint (no argument rewriting, no runtime interception); flip reactively only if stale-sessionID delegation is observed |
| `update` | "notify" | **KEEP** — notify never auto-installs, safe for the pinned 2.5.1; "disable" only to silence notices |

Caveats checked and closed:

- **Compaction thresholds**: custom models without `limit` fall back
  to a 200k context assumption — all four template entries carry
  real limits (ctx/input 1M; output 128k glm / 384k deepseek), so
  auto-compaction fires at the true 85% mark, not the fallback.
- **Template purity**: the template sets none of
  `warming`/`compaction`/`update` — verified; the deployment runs
  pure defaults on all three.
- **slim's own `autoUpdate`** (default true, separate from
  opencode's `update`): controls only the Slim TUI's update notices,
  not the opencode binary; default-first → leave it (watch-item: it
  is the knob that would surface slim update prompts).

Reactive levers (documented; apply only if observed): compaction
`keep.tokens` up (e.g. 24k) if exact recent details get lost in
500+ message sessions; `autoinvoke_skills` filter list if a bundled
skill's description mis-routes; `freshForIndependentWork: true` if
stale-sessionID delegation bleeds context across deliverables;
`update: "disable"` if notices are noise.

Manual test checklist (user-side, default-state verification):
`docs/review/stage-3/3a-manual-tests.md` — T1 (real image paste
through the fixed config) is the one evidence piece this session
cannot produce.

## 7. Watch-item research (pre-gate, 2026-12-15)

Deep-dive on the four open watch-items (slim 3.0.9 vs 3.0.8 dist,
npm-packed `@opencode-ai/plugin` 1.17.13/1.18.32, the GitHub
tracker; reports 2026-12-15). All verdicts are analysis only — no
config changes.

1. **#1974 — NOT APPLICABLE to this deployment** (verified against
   our template): the breaking change is scoped to a custom
   **`council` synthesis** prompt — 3.0.8's `ensureCouncilPrompt`
   fired only for `name === "council"` (three guarded call sites);
   councillor seats never received the report injection before or
   after. Our config defines seat prompts only (alpha/beta/gamma
   focus directives) and no synthesis override → the built-in
   default prompt (three-section report + compaction exception)
   still applies unchanged. Reactive note: if a custom council
   prompt is ever added, append this block (3.0.9 no longer
   re-injects it; the compaction exception is still auto-appended):

   ```
   Report:

   ## Council Response
   Synthesize the supplied findings and dissent. If no seat
   answered, report synthesis unavailable.

   ## Per-Councillor Details
   By exact seat name: insight and stated confidence, or failure
   status.

   ## Council Summary
   Among replies: Consensus Level (unanimous | majority | split),
   agreements, disagreements and resolution, uncertainty, next
   action.
   ```

2. **Plugin-API skew — CLOSED, no risk**: `@opencode-ai/plugin`
   1.17.13 vs 1.18.32 are **byte-identical except `package.json`**
   (the package is a types-only shim re-exporting from
   `@opencode-ai/sdk`; only its sdk dependency and optional
   @opentui peers moved). Slim's v2 `./server` entry is
   self-contained (the plugin runtime is bundled; sdk is type-only
   — no runtime import anywhere in the dist). Future opencode-bump
   checklist: diff **`@opencode-ai/sdk`** (AgentConfig / Message /
   Part / Event / UserMessage / Model / Provider + the `v2`
   subpath), the `Hooks` interface names/signatures, `PluginInput`,
   the `tool()` signature, and that the host still resolves the
   `./server` + `./tui` subpath exports. Also re-verify
   `experimental.subagent_depth` semantics on host bumps
   (experimental keys may change between releases).

3. **`autoUpdate` (default true) — benign, keep**: TUI-only — a
   one-shot check 1.5 s after TUI setup (registry.npmjs.org, 4 s
   timeout); on a strictly-newer same-major release: a 10 s toast +
   a `sidebar.footer` badge. **Never auto-installs** (no install
   code exists in the runtime — the schema's "automatic
   installation" wording is not backed by code). Nothing in
   server/headless logs. `install --no-tui` is the installer's
   non-interactive switch, not the runtime gate — the user's TUI
   will show the toast when a newer 3.x lands. Kill switch if
   unwanted: `autoUpdate: false` (note: `disabled_hooks:
   ["auto-update-checker"]` is ignored). Default-first → leave it.

4. **#1991 — reactive playbook, no reliable recovery**: open
   upstream, no fix; version-independent (reproduces on 2.4.4/2.4.5
   × 3.0.8/3.0.9; the reporter's quarantine/reinstall/log-prune
   mitigations all failed). Symptoms: plugin "loads" but no slim
   log file, no `[v2]` lines, prompts hang 60–100 s → HTTP 499,
   stuck finalizer. If hit: (a) `env | grep -i opencode` + check
   `OPENCODE_LOG_DIR` (the logger honors it unconditionally);
   (b) `opencode run --print-logs --log-level debug` — does the
   plugin factory ever resolve? (splits host-never-calls-setup vs
   module-evaluation wedge); (c) a fresh opencode process is the
   only known reset (the reporter's one good boot was
   daemon-spawned); (d) track the issue. Do not treat a version
   change as a fix.

## 8. Manual verification record (user, 2026-12-15)

All manual tests pass (user-run in new sessions on the live config;
checklist `docs/review/stage-3/3a-manual-tests.md`):

- **T1 — image paste in a glm session**: no 400; the
  save-and-delegate behavior works end-to-end. This was the one
  evidence piece the session could not produce — the host-side fix
  is now functionally verified, not just config-verified.
- T2 explorer MCPs, T3 advisory→observer depth, T4 council report
  (normal three-section format), T5 LSP, T6 compaction, T7 update
  notices — all as expected.

Cross-file consistency pass (2026-12-15, pre-gate): stale slim
3.0.8 references fixed in REFERENCE.md + INSTALLATION.md; the Image
Analysis Workflow section synced with the verified behavior
(`image_routing` now explicit; the PDF/uri/tool-media limitation
documented; the glm text-only modalities declaration documented as
load-bearing, with the future-model rule). CHANGELOG 3.0.8 mentions
are historical records — correctly untouched.

Post-sync validation re-run: **169 passed, 0 failed, 1 warning out
of 170** — identical to the Stage-2-close baseline; the transient
168/0/2 reading during implementation was the documented health-probe
pattern, not a regression.
