#!/usr/bin/env bash
# models.sh — Shared model catalog
#
# Single source of truth for the Huawei MaaS model list. Sourced by
# 02_litellm.sh (config generation), 05_validate.sh (validation),
# 03d_pi.sh (Pi agent config), and bootstrap.sh (helper sourcing for
# the install pipeline).
#
# Upstream wiring: OpenAI-format deployments use LiteLLM's native
# huawei_maas/<model> provider (openai_like registry — pricing, context
# limits, capability flags, and off-peak pricing come from LiteLLM's
# built-in cost map; no model_info is emitted for them). Anthropic-format
# deployments (claude-* passthrough for Claude Code) use the custom
# anthropic/ provider, which LiteLLM does not know — the cost/limit/capability
# fields below feed ONLY those deployments' model_info.
#
# To add/remove a model: edit this file, then update opencode.json.template
# and model_catalog.json. If the model surfaces
# reasoning (reasoning_effort pass-through or thinking mode), add it to
# REASONING_MODELS. If it accepts image input (multimodal), add it to
# VISION_MODELS and set modalities to include "image" in input on its
# opencode.json.template entries. Update
# configs/opencode/oh-my-opencode-slim.json.template only if agents
# should be assigned the new model.
#
# Format: model_name:tpm:rpm:max_tokens:max_input:max_output:input_cost:output_cost:cache_read_cost:cache_creation_cost
# cache_read_cost: cost per token for cache hit (0 if no cache support)
# cache_creation_cost: cost per token for cache write (0 if no cache support)
# max_tokens: max OUTPUT tokens (LiteLLM cost-map semantics; matches the
# native huawei_maas rows). max_input is the context window.
# Limits per official MaaS model list (support.huaweicloud.com/model-list-maas):
# RPM 100, TPM 2,000,000 — per ACCOUNT per model, NOT per key: all keys,
# sub-accounts, and endpoints share one pool per model (verified empirically
# 2026-12-11 — docs/review/archive/stage-1/1a-deployments.md §2b). A 4 QPS burst cap
# and stability protection (ModelArts.81111) apply on top. Each deployment
# declares the full account pool; a model's 2 deployments (OpenAI + Anthropic
# formats) share it — simultaneous max use of both formats can exceed the
# pool and draws tolerated 429s (unusual in practice).
# Costs per Huawei MaaS price sheet (support.huaweicloud.com/intl/en-us/
# price-maas/price-maas-0002.html) — must match LiteLLM's huawei_maas/*
# cost-map rows (verified: glm-5.3 1.4e-6/4.4e-6/2.6e-7,
# deepseek-v4.1-flash-1214 3e-7/1.2e-6/6e-9 — the 1214 row is on LiteLLM
# main but not yet in a release; see COST_MAP_PENDING_MODELS). Enforced by
# 05's pricing-drift check against the running container's cost map (or,
# for pending models, against the emitted model_info).

MODELS=(
  "glm-5.3:2000000:100:128000:1000000:128000:0.0000014:0.0000044:0.00000026:0"
  "deepseek-v4.1-flash-1214:2000000:100:384000:1000000:384000:0.0000003:0.0000012:0.000000006:0"
)

MODEL_COUNT=${#MODELS[@]}
# Total deployments = keys × models × 2 formats (OpenAI + Anthropic)

# Off-peak pricing (deepseek-v4.1-flash-1214: 50% of peak; glm-5.3 flat).
# Schedule per the MaaS price sheet (updated 2026-12-28): peak = workdays
# 09:00-12:00 + 14:00-18:00 Beijing (weekday_timezone Asia/Shanghai);
# off-peak = all other hours + weekends (Chinese public holidays are also
# off-peak upstream but inexpressible in LiteLLM's weekday schema — the
# native cost-map row omits them too; best-effort parity with upstream's
# own encoding). The windows below are UTC (Beijing − 8h): workday peak
# 01:00-04:00 + 06:00-10:00 UTC → off-peak 00:00-01:00, 04:00-06:00,
# 10:00-00:00; weekends all day.
# Format: model_name|<off_peak_pricing JSON object> — the object is the
# complete LiteLLM off_peak_pricing block (hours_utc, windows, weekday_
# timezone, and the rate fields), emitted verbatim into model_info and
# compared key-by-key by 05's pricing-drift check. Mirrors the native
# huawei_maas cost-map row (LiteLLM main carries it; released versions
# do not yet — see COST_MAP_PENDING_MODELS).
# Only models with off-peak pricing are listed. Rates are absolute values.
# off_peak_pricing goes in model_info (NOT litellm_params) per LiteLLM docs.
OFF_PEAK_PRICING=(
  "deepseek-v4.1-flash-1214|{\"weekday_timezone\": \"Asia/Shanghai\", \"windows\": [{\"hours_utc\": [\"00:00-01:00\", \"04:00-06:00\", \"10:00-00:00\"], \"weekdays\": [1, 2, 3, 4, 5]}, {\"hours_utc\": \"00:00-00:00\", \"weekdays\": [6, 7]}], \"input_cost_per_token\": 0.00000015, \"output_cost_per_token\": 0.0000006, \"cache_read_input_token_cost\": 0.000000003}"
)

# Models whose huawei_maas cost-map row the INSTALLED LiteLLM does not yet
# ship (the row exists on LiteLLM main; verified absent from 1.115.0 and
# 1.115.1). For these, 02 emits full model_info on the OpenAI-format
# deployment too (pricing, limits, capabilities, off-peak) — normally the
# native cost map supplies those — and 05's pricing-drift check validates
# the emitted block against this catalog instead of the container's cost
# map. Removal condition: the litellm pin bump whose release carries the
# row (check with: docker exec <litellm> python -c "from litellm import
# model_cost; print('huawei_maas/<model>' in model_cost)") — then delete
# the entry here, drop the OpenAI-side model_info emission, and the drift
# check reverts to the cost-map path automatically.
COST_MAP_PENDING_MODELS=(
  "deepseek-v4.1-flash-1214"
)

# Models that surface reasoning — via reasoning_effort pass-through
# (glm-5.3) or thinking mode (deepseek-v4.1-flash-1214)
# (glm-5.3: low/high/max — low = lightweight, high = enhanced, max = deep,
#  MaaS default max; the stack pins high as the documented deviation;
#  always thinks. deepseek-v4.1-flash-1214: effort ignored by MaaS on the
#  OpenAI endpoint, officially none/low/high/max on the anthropic
#  endpoint — high or max = deep, default high)
REASONING_MODELS=(
  "glm-5.3"
  "deepseek-v4.1-flash-1214"
)

# Models that accept image input (multimodal)
VISION_MODELS=(
  "deepseek-v4.1-flash-1214"
)

# Models whose upstream supports assistant prefill (continuing from a
# partial assistant message). Mirrors the native huawei_maas cost-map rows,
# which carry supports_assistant_prefill only for deepseek-v4.1-flash-1214.
ASSISTANT_PREFILL_MODELS=(
  "deepseek-v4.1-flash-1214"
)

# ── Catalog predicates (shared by 02's emission and 05's checks) ──
# get_off_peak_pricing <model> → prints the model's off_peak_pricing JSON
# object (models.sh entry format: name|<object>), rc 1 when none.
get_off_peak_pricing() {
  local model="$1" entry name
  for entry in "${OFF_PEAK_PRICING[@]}"; do
    name="${entry%%|*}"
    if [ "$name" = "$model" ]; then
      echo "${entry#*|}"
      return 0
    fi
  done
  return 1
}

# supports_reasoning <model> — in REASONING_MODELS
supports_reasoning() {
  local model="$1" m
  for m in "${REASONING_MODELS[@]}"; do
    [ "$m" = "$model" ] && return 0
  done
  return 1
}

# supports_vision <model> — in VISION_MODELS
supports_vision() {
  local model="$1" m
  for m in "${VISION_MODELS[@]}"; do
    [ "$m" = "$model" ] && return 0
  done
  return 1
}

# supports_assistant_prefill <model> — in ASSISTANT_PREFILL_MODELS
supports_assistant_prefill() {
  local model="$1" m
  for m in "${ASSISTANT_PREFILL_MODELS[@]}"; do
    [ "$m" = "$model" ] && return 0
  done
  return 1
}

# is_cost_map_pending <model> — in COST_MAP_PENDING_MODELS (the installed
# LiteLLM's cost map lacks the model's huawei_maas row; 02 emits full
# model_info on its OpenAI deployment, 05 validates against the emission)
is_cost_map_pending() {
  local model="$1" p
  for p in "${COST_MAP_PENDING_MODELS[@]}"; do
    [ "$p" = "$model" ] && return 0
  done
  return 1
}

# ── Catalog validation ──
# Verifies cross-array consistency. Call before config generation or validation.
# Returns 0 if valid, 1 with error message on stderr if not.
validate_catalog() {
  local errors=0
  local model_names=()
  for entry in "${MODELS[@]}"; do
    local name="${entry%%:*}"
    model_names+=("$name")
    # Verify 10 fields
    local field_count
    field_count=$(echo "$entry" | tr ':' '\n' | wc -l)
    if [ "$field_count" -ne 10 ]; then
      echo "validate_catalog: $name has $field_count fields (expected 10)" >&2
      errors=$((errors + 1))
    fi
  done

  # Verify OFF_PEAK_PRICING names ⊆ MODELS names and name|JSON format
  for entry in "${OFF_PEAK_PRICING[@]}"; do
    local name="${entry%%|*}"
    if ! printf '%s\n' "${model_names[@]}" | grep -qxF "$name"; then
      echo "validate_catalog: OFF_PEAK_PRICING model '$name' not in MODELS" >&2
      errors=$((errors + 1))
    fi
    local op_json="${entry#*|}"
    if ! printf '%s' "$op_json" | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    assert isinstance(d, dict), 'not an object'
    for k in ('input_cost_per_token', 'output_cost_per_token'):
        assert k in d, 'missing ' + k
    assert ('hours_utc' in d) or ('windows' in d), 'no hours_utc or windows'
except Exception as e:
    sys.exit(1)" 2>/dev/null; then
      echo "validate_catalog: OFF_PEAK_PRICING '$name' JSON invalid (expected name|{off_peak_pricing object})" >&2
      errors=$((errors + 1))
    fi
  done

  # Verify COST_MAP_PENDING_MODELS names ⊆ MODELS names
  for name in "${COST_MAP_PENDING_MODELS[@]}"; do
    if ! printf '%s\n' "${model_names[@]}" | grep -qxF "$name"; then
      echo "validate_catalog: COST_MAP_PENDING_MODELS model '$name' not in MODELS" >&2
      errors=$((errors + 1))
    fi
  done

  # Verify REASONING_MODELS names ⊆ MODELS names
  for name in "${REASONING_MODELS[@]}"; do
    if ! printf '%s\n' "${model_names[@]}" | grep -qxF "$name"; then
      echo "validate_catalog: REASONING_MODELS model '$name' not in MODELS" >&2
      errors=$((errors + 1))
    fi
  done

  # Verify VISION_MODELS names ⊆ MODELS names
  for name in "${VISION_MODELS[@]}"; do
    if ! printf '%s\n' "${model_names[@]}" | grep -qxF "$name"; then
      echo "validate_catalog: VISION_MODELS model '$name' not in MODELS" >&2
      errors=$((errors + 1))
    fi
  done

  # Verify ASSISTANT_PREFILL_MODELS names ⊆ MODELS names
  for name in "${ASSISTANT_PREFILL_MODELS[@]}"; do
    if ! printf '%s\n' "${model_names[@]}" | grep -qxF "$name"; then
      echo "validate_catalog: ASSISTANT_PREFILL_MODELS model '$name' not in MODELS" >&2
      errors=$((errors + 1))
    fi
  done

  [ "$errors" -eq 0 ]
}
