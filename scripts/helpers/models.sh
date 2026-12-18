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
# deepseek-v4.1-flash-1017 3e-7/1.2e-6/6e-9). Enforced by 05's pricing-drift
# check against the running container's cost map.

MODELS=(
  "glm-5.3:2000000:100:128000:1000000:128000:0.0000014:0.0000044:0.00000026:0"
  "deepseek-v4.1-flash-1017:2000000:100:384000:1000000:384000:0.0000003:0.0000012:0.000000006:0"
)

MODEL_COUNT=${#MODELS[@]}
# Total deployments = keys × models × 2 formats (OpenAI + Anthropic)

# Off-peak pricing (Huawei MaaS Period 2: 21:00-07:59 GMT+8 = 13:00-00:00 UTC;
# 50% of peak for deepseek-v4.1-flash-1017; glm-5.3 has flat pricing).
# Anthropic-format deployments only — the native huawei_maas cost map
# already carries this schedule for OpenAI-format deployments.
# Format: model_name|hours_utc|input_cost|output_cost|cache_read_cost
# Only models with off-peak pricing are listed. Rates are absolute values.
# off_peak_pricing goes in model_info (NOT litellm_params) per LiteLLM docs.
OFF_PEAK_PRICING=(
  "deepseek-v4.1-flash-1017|13:00-00:00|0.00000015|0.0000006|0.000000003"
)

# Models that surface reasoning — via reasoning_effort pass-through
# (glm-5.3) or thinking mode (deepseek-v4.1-flash-1017)
# (glm-5.3: low/high/max — low = lightweight, high = enhanced, max = deep,
#  MaaS default max; the stack pins high as the documented deviation;
#  always thinks. deepseek-v4.1-flash-1017: effort ignored by MaaS on the
#  OpenAI endpoint, officially none/low/high/max on the anthropic
#  endpoint — high or max = deep, default high)
REASONING_MODELS=(
  "glm-5.3"
  "deepseek-v4.1-flash-1017"
)

# Models that accept image input (multimodal)
VISION_MODELS=(
  "deepseek-v4.1-flash-1017"
)

# Models whose upstream supports assistant prefill (continuing from a
# partial assistant message). Mirrors the native huawei_maas cost-map rows,
# which carry supports_assistant_prefill only for deepseek-v4.1-flash-1017.
ASSISTANT_PREFILL_MODELS=(
  "deepseek-v4.1-flash-1017"
)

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

  # Verify OFF_PEAK_PRICING names ⊆ MODELS names and 5-field format
  for entry in "${OFF_PEAK_PRICING[@]}"; do
    local name="${entry%%|*}"
    if ! printf '%s\n' "${model_names[@]}" | grep -qxF "$name"; then
      echo "validate_catalog: OFF_PEAK_PRICING model '$name' not in MODELS" >&2
      errors=$((errors + 1))
    fi
    local op_field_count
    op_field_count=$(echo "$entry" | tr '|' '\n' | wc -l)
    if [ "$op_field_count" -ne 5 ]; then
      echo "validate_catalog: OFF_PEAK_PRICING '$name' has $op_field_count fields (expected 5: name|hours|input|output|cache)" >&2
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
