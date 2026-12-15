# Stage 3d — Pi Agent (dossier)

Status: **FOR REVIEW — research in flight**
Built: 2026-12-16 · branch `opencode-v2` @ `c6b48d6` (VERSION 2.3.0)
User order: opencode → codex → claude → **pi** (the last tool).

## Evidence base

- **Live**: pi **1.4.0** (`~/.pi/agent/bin/pi`); `models.json` — the
  LiteLLM provider (`openai-completions` API, `baseUrl
  http://127.0.0.1:4000/v1`, the virtual key) with both models
  (contextWindow 1000000, maxTokens 128000/384000) and **no modality
  declarations**; `settings.json` — **`defaultModel: "deepseek-v3.2"`
  is STALE** (a model that no longer exists in models.json — a
  leftover from an older setup); `mcp.json` — drawio + rea;
  skills dir present.
- **Local testing (2026-12-16)**: functional smoke, payload
  measurement (SpendLogs), CLI surface survey.
- **Research (in flight)**: latest version + changelog 1.4.0 → 1.6.0,
  config surface, capabilities, MCP handling, gateway best practices.

## 1. What the local testing established

1. **End-to-end works**: `pi -p "Reply with exactly: ok"` → "ok"
   through the gateway (on glm — the stale defaultModel did not
   break the run; pi fell back gracefully).
2. **Payload is the leanest of all four tools**: ~**2.5k prompt
   tokens** for the smoke — the MCP tool schemas are **not
   inlined** (vs codex ~195k with rea, claude ~3.2k compact). The
   lean-bundle question does not apply.
3. **The stale defaultModel finding**: `settings.json` carries
   `defaultModel: "deepseek-v3.2"` — a model that no longer exists
   in models.json. Harmless today (graceful fallback observed) but
   config debt; the fix is to point it at glm-5.3 (or remove it and
   let the default resolve).
4. **The CLI surface**: `pi update` (self/extensions/model catalogs),
   `pi config`, `pi auth`, `pi mcp`, `pi install/remove` for
   extensions; `--model <pattern>` supports `provider/id` and an
   optional **`:thinking` suffix** — pi's per-model thinking
   control (the effort-control mechanism to verify).
5. **models.json has no modality declarations** — the image-in-glm
   question (does pi gate pasted images per model?) is open.

## 2. Items for decision (pending research)

- **3d-1 [PROPOSE]** Version posture: 1.4.0 → 1.6.0 (changelog +
  breaking changes pending the research).
- **3d-2 [PROPOSE]** Fix the stale `defaultModel` (config debt).
- **3d-3 [QUESTION]** Capabilities audit: subagents, web search,
  image/modality handling, thinking/effort control, compaction —
  pending the research.
- **3d-4 [KEEP?]** MCP registrations (drawio + rea) — measured
  harmless (not inlined); confirm with the research.
- **3d-5 [PROPOSE]** Fill the TOOLS.md Pi section (fold-in recorded
  in plan.md) — completing the five-tool comparison.

## 3. Questions for this gate

Pending the research lane — finalized with the dossier revision.
