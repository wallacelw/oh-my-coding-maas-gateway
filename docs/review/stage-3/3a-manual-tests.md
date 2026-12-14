# Stage 3a — manual test checklist (user-side)

Default-state verification of the 3a changes. All tests run in a
**new session** — running sessions predate the config change.
Branch `opencode-v2` @ `b127b94` (2026-12-15).

## T1. Image paste in a glm session (the headline test)

- Start a new session on the default preset (LiteLLM/glm-5.3), paste
  an inline image (screenshot PNG/JPEG), then ask about it.
- **Expected**: no 400; the image is saved under
  `.opencode/images/<session>/`; the response references the saved
  path and/or an @observer (deepseek) description.
- **Known limitation (not a regression)**: uri-referenced files,
  PDFs, and tool-produced media stay inline — a pasted PDF may
  still 400 (upstream limitation, documented in the dossier §1.1).
- **Report back**: worked / 400 anyway / saved but no delegation.

## T2. Explorer MCP inheritance (3.0.9 default)

- In a new session, ask the explorer subagent for a docs lookup
  (context7) or a GitHub code search (gh_grep).
- **Expected**: both tools are available to explorer — the 3.0.9
  default `[context7, gh_grep]` now applies (our legacy empty list
  was removed with the config-debt cleanup).

## T3. Advisory subagent → @observer (subagent_depth 2)

- In a glm session, ask an advisory subagent (explorer/oracle) a
  question that requires describing a pasted image.
- **Expected**: the subagent can delegate to @observer (the depth-2
  chain: session → advisory → observer).

## T4. Council synthesis (#1974 — verified not applicable)

- Run a council synthesis on any open decision.
- **Expected**: the normal three-section report (## Council
  Response / ## Per-Councillor Details / ## Council Summary) — we
  define seat prompts only (alpha/beta/gamma focus directives) and
  no synthesis override, so the built-in default prompt still
  carries the report (dossier §7). Seat outputs are per-seat focus
  answers and never carried the report format.
- **If a custom council synthesis prompt is ever added**: append
  the report block from dossier §7 (3.0.9 no longer re-injects it).

## T5. Language servers (lsp: true)

- Open a file with an obvious type error; check diagnostics/hover.
- **Expected**: LSP diagnostics work (built-in language servers,
  enabled by design — slim PR #422).

## T6. Compaction (passive, long sessions)

- No action. In 500+ message sessions auto-compaction fires near
  the 85% mark (summary type, keep.tokens 15000 verbatim tail,
  background on).
- **If exact recent details ever seem lost after a compaction**: the
  reactive lever is `compaction.keep.tokens` up (e.g. 24k) —
  dossier §6.

## T7. Update notices (default "notify")

- On startup, opencode may show an available-update notice.
- **Expected & harmless**: notify never auto-installs; the 2.5.1 pin
  is safe. `update: "disable"` only if the notices are noise.
