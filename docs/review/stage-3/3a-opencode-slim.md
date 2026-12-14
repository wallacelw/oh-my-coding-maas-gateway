# Stage 3a — opencode + slim (dossier)

Status: **FOR REVIEW** — gate 3a
Built: 2026-12-15 · branch `opencode-v2` @ `e8d6a6c` (VERSION 2.3.0)

## Evidence base

- **Live**: opencode 2.5.1 (current with upstream); slim 3.0.8
  installed (3.0.9 latest — the born-stale pin); the live configs
  (opencode.json: model LiteLLM/glm-5.3, agents explore+general, mcp
  drawio+rea, websearch tinyfish, the `lsp: true` installer re-add
  visible; slim config: Observer enabled with deepseek,
  `image_routing` unset).
- **Research** (npm tarballs 3.0.8/3.0.9, the slim GitHub releases,
  opencode docs/changelog — report 2026-12-15).

## 1. What the research established

1. **slim 3.0.9**: fixes + additive config (sidebar colors,
  `autoinvoke_skills`, fresh-child delegation, MCP-name warnings,
  cache-monitor re-arm, non-Bun host robustness). Engine floor moves
  to ≥2.4.3 (we run 2.5.1 ✓). `install --no-tui` unchanged. One
  **breaking** change (#1974): custom Council prompts are now
  preserved verbatim — Slim no longer re-injects the default report
  sections over them. **We define custom council-seat prompts** (the
  focus directives), so seat outputs may lose the standard report
  format after the bump — a watch-item, not a blocker (the council
  synthesis still works; add report-format lines to the seat prompts
  if output structure degrades).
2. **The deferred image-400 has a direct fix**: the slim plugin's
  **Observer + `image_routing: "auto"`** — capability-aware routing:
  vision-capable models keep attachments inline; **text-only chains
  (glm) get pasted images saved to `.opencode/images/<session>/` with
  a delegation nudge to `@observer`** (deepseek, the vision model) —
  instead of forwarding to glm and eating the upstream 400. Observer
  is already enabled in our config; only `image_routing` is unset
  (legacy conditional behavior — which the 400 slipped through).
  Caveats: saved images persist (clean `.opencode/images/`
  periodically); covers pasted PNG/JPEG/GIF/WebP only.
3. **The `lsp: true` re-add is intentional and unfixed** in 3.0.9
  (byte-identical installer code; PR #422 by design). The guard only
  fires when `lsp` is undefined — **defining `"lsp": false`
  explicitly neutralizes it** (no more per-install config rewrites).
4. **Unadopted v2 features, assessed**:
   - **Code Mode** — already implicitly adopted (MCP tools are
     reached via `execute` by default; this very session runs it).
     KEEP.
   - **Automations** — default-on in 2.4+, and in active use here.
     KEEP.
   - **Worktrees** — default-on, unused, harmless. KEEP.
   - **SDK** — for embedding opencode in your own tooling; not needed.
     Skip.
   - **`compatibility.cacheFormat: "anthropic"`** — the docs call it
     out for *Claude* models via OpenAI proxies like LiteLLM; we route
     glm/deepseek (not Claude), so N/A — noted for 3b.
   - **Native compaction, plugin auto-update (our exact-version pin
     correctly avoids drift), MCP pooling** — sound as-is.
5. **Websearch**: opencode now offers a `"random"` provider that
   fails over across Exa/Firecrawl/Parallel/Tavily/TinyFish on
   rate-limits — it would auto-upgrade if EXA/TAVILY keys ever appear
   in the environment, while behaving like tinyfish today (zero-key).

## 2. Items for decision

### 3a-1 [PROPOSE] slim 3.0.8 → 3.0.9

Fixes + additive config; floor satisfied; installer interface
unchanged. Watch-item: the Council-prompt behavioral change (above).

### 3a-2 [PROPOSE] `image_routing: "auto"` — the image-400 fix

One key in the slim config (Observer already enabled with deepseek).
Resolves the deferred 2b finding: pasted images in glm sessions route
to the vision model instead of 400ing. Documents the persistence
caveat.

### 3a-3 [PROPOSE] `"lsp": false` in the opencode template

Neutralizes the installer's `lsp: true` re-add (the guard only fires
when undefined) — ends the per-install config-rewrite churn. Harmless
under v2 (the key is ignored either way).

### 3a-4 [PROPOSE] The small-fixes bundle

- REFERENCE:641 wording — "dropped language servers" → accurate
  wording (v2 accepts the `lsp` key but does not run v1-style
  language servers).
- SKILL.md: a standalone-install note (the installed copy's
  repo-root links don't resolve; the key commands inlined).

### 3a-5 [QUESTION] Websearch provider

Keep `tinyfish` (zero-key, working) or switch to `"random"` (fails
over across providers; auto-upgrades if EXA/TAVILY keys ever land in
the environment; behaves as tinyfish today).

### 3a-6 [KEEP] The assessed features

Code Mode (adopted), automations (in use), worktrees (dormant),
exact-version plugin pin (no auto-drift), the current
agents/permissions/mcp structure (verified live).

## 3. Implementation & validation plan (approved items only)

| Item | Touches |
|---|---|
| 3a-1 | versions.sh SLIM_VERSION, template $schema + plugin pin, 03a re-run |
| 3a-2 | slim preset template + live config |
| 3a-3 | opencode template + live config |
| 3a-4 | REFERENCE.md, SKILL.md |
| 3a-5 | opencode template websearch (if switched) |

Validation: 03a re-run (idempotent; slim 3.0.9 installs); live config
verification (plugin pin, image_routing, lsp:false); `slim doctor`
clean; `./scripts/05_validate.sh --skip-codex` full pass; a
functional image-routing check (paste-level — config-verified).

## 4. Questions for this gate

1. **3a-1**: approve the slim 3.0.9 bump (with the Council watch-item)?
2. **3a-2**: apply `image_routing: "auto"` (the image-400 fix)?
3. **3a-3/4**: the lsp neutralization + small-fixes bundle?
4. **3a-5**: websearch — keep `tinyfish` or switch to `"random"`?
