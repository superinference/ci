#!/bin/bash
# FRITO CI — Config structure, validation, provider entries
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

echo ""
echo "$(bold 'Config Validation Tests')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"
echo ""

# Capture the provider manifest once so the known-provider allowlists are
# DISCOVERY-DRIVEN (from `ami --introspect .providers[].id`) rather than a
# hardcoded string that silently drifts as the agent gains providers
# (azure-openai, google-vertex, anthropic-vertex, amazon-bedrock, …).
# `ami` ships a `.id` per provider; we add a few local-only aliases that the
# manifest legitimately omits (ollama = local, together/github = aliases).
# If introspect is unavailable (offline/keyless), fall back to the static list.
INTRO_JSON=$($AMI --introspect 2>/dev/null || true)
MANIFEST_PROVIDERS=$(echo "$INTRO_JSON" | jq -r '.providers[]?.id // empty' 2>/dev/null | sort -u | tr '\n' ' ' || true)
LOCAL_ALIAS_PROVIDERS="ollama together github"
STATIC_KNOWN_PROVIDERS="google groq openrouter cerebras mistral huggingface deepseek xai togetherai together ollama openai anthropic github luma cohere fireworks perplexity deepinfra alibaba nvidia azure-openai google-vertex anthropic-vertex amazon-bedrock vertex bedrock"
if [ -n "$MANIFEST_PROVIDERS" ]; then
  DISCOVERED_PROVIDERS="$MANIFEST_PROVIDERS $LOCAL_ALIAS_PROVIDERS"
else
  DISCOVERED_PROVIDERS="$STATIC_KNOWN_PROVIDERS"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 1: Config Source Available
# ═══════════════════════════════════════════════════════════════════
section "Config Source"

if [ -n "${FRITO_JSON:-}" ]; then
  pass "config: FRITO_JSON env var set (${#FRITO_JSON} chars)"
elif [ -f "$FRITO_CONFIG" ]; then
  pass "config: file exists ($FRITO_CONFIG)"
  [ -r "$FRITO_CONFIG" ] && pass "config: file readable" || fail "config: file readable"
  FSIZE=$(stat -c%s "$FRITO_CONFIG" 2>/dev/null || stat -f%z "$FRITO_CONFIG" 2>/dev/null || echo "0")
  [ "$FSIZE" -gt 10 ] && pass "config: file non-empty (${FSIZE}B)" || fail "config: file non-empty" "${FSIZE}B"
  [ "$FSIZE" -lt 100000 ] && pass "config: file size reasonable (<100KB)" || fail "config: file size" "${FSIZE}B"
else
  fail "config: available" "no FRITO_JSON env var and $FRITO_CONFIG not found"
  summary
  exit 1
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 2: Valid JSON
# ═══════════════════════════════════════════════════════════════════
section "JSON Validity"

if frito_jq . >/dev/null 2>&1; then
  pass "json: valid JSON"
else
  fail "json: valid JSON" "parse error"
  summary
  exit 1
fi

ROOT_TYPE=$(frito_jq -r 'type')
[ "$ROOT_TYPE" = "object" ] && pass "json: root is object" || fail "json: root type" "$ROOT_TYPE"

KEY_COUNT=$(frito_jq 'keys | length')
[ "$KEY_COUNT" -gt 0 ] && pass "json: has $KEY_COUNT top-level keys" || fail "json: has keys"

pass "json: no syntax errors"

# ═══════════════════════════════════════════════════════════════════
# SECTION 3: Required Top-Level Fields
# ═══════════════════════════════════════════════════════════════════
section "Top-Level Fields"

for field in "enabled" "quality" "referenceProvider" "referenceModel" "providers"; do
  if frito_jq -e "has(\"$field\")" >/dev/null 2>&1; then
    pass "field: .$field exists"
  else
    fail "field: .$field exists"
  fi
done

ENABLED_TYPE=$(frito_jq -r '.enabled | type' 2>/dev/null || echo "missing")
[ "$ENABLED_TYPE" = "boolean" ] && pass "type: .enabled is boolean" || fail "type: .enabled" "$ENABLED_TYPE"

QUALITY_TYPE=$(frito_jq -r '.quality | type' 2>/dev/null || echo "missing")
[ "$QUALITY_TYPE" = "string" ] && pass "type: .quality is string" || fail "type: .quality" "$QUALITY_TYPE"

REF_PROV_TYPE=$(frito_jq -r '.referenceProvider | type' 2>/dev/null || echo "missing")
[ "$REF_PROV_TYPE" = "string" ] && pass "type: .referenceProvider is string" || fail "type: .referenceProvider" "$REF_PROV_TYPE"

REF_MODEL_TYPE=$(frito_jq -r '.referenceModel | type' 2>/dev/null || echo "missing")
[ "$REF_MODEL_TYPE" = "string" ] && pass "type: .referenceModel is string" || fail "type: .referenceModel" "$REF_MODEL_TYPE"

PROVIDERS_TYPE=$(frito_jq -r '.providers | type' 2>/dev/null || echo "missing")
[ "$PROVIDERS_TYPE" = "object" ] && pass "type: .providers is object" || fail "type: .providers" "$PROVIDERS_TYPE"

# ═══════════════════════════════════════════════════════════════════
# SECTION 4: Quality Field Values
# ═══════════════════════════════════════════════════════════════════
section "Quality Settings"

QUALITY=$(frito_jq -r '.quality')
VALID_QUALITIES="speed balanced quality"
if echo "$VALID_QUALITIES" | grep -qw "$QUALITY"; then
  pass "quality: valid value ($QUALITY)"
else
  fail "quality: valid value" "got: $QUALITY, expected: $VALID_QUALITIES"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 5: Reference Provider & Model
# ═══════════════════════════════════════════════════════════════════
section "Reference Config"

REF_PROVIDER=$(frito_jq -r '.referenceProvider')
REF_MODEL=$(frito_jq -r '.referenceModel')

[ -n "$REF_PROVIDER" ] && [ "$REF_PROVIDER" != "null" ] && pass "ref: provider set ($REF_PROVIDER)" || fail "ref: provider set"
[ -n "$REF_MODEL" ] && [ "$REF_MODEL" != "null" ] && pass "ref: model set ($REF_MODEL)" || fail "ref: model set"

# Reference provider must be one the agent actually supports (discovered set).
echo "$DISCOVERED_PROVIDERS" | grep -qw "$REF_PROVIDER" && pass "ref: provider is known ($REF_PROVIDER)" || fail "ref: provider is known" "$REF_PROVIDER"

# The reference model must be one the agent actually advertises for the reference
# provider — validated against the manifest (`ami --introspect
# .providers[].models`), not a hardcoded list. Pass/fail, auto-sensed. Only skip if
# the manifest exposes no model list for that provider (nothing to validate against).
REF_PROVIDER_MODELS=$(echo "$INTRO_JSON" | jq -r --arg id "$REF_PROVIDER" '.providers[]? | select(.id==$id) | .models[]?' 2>/dev/null || true)
if [ -n "$REF_PROVIDER_MODELS" ]; then
  if echo "$REF_PROVIDER_MODELS" | grep -qx "$REF_MODEL"; then
    pass "ref: model advertised by $REF_PROVIDER ($REF_MODEL)"
  else
    fail "ref: model advertised by $REF_PROVIDER" "$REF_MODEL not in manifest models"
  fi
else
  skip "ref: model advertised by $REF_PROVIDER" "manifest exposes no model list for $REF_PROVIDER"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 6: Enabled Flag
# ═══════════════════════════════════════════════════════════════════
section "Enabled Flag"

ENABLED=$(frito_jq -r '.enabled')
[ "$ENABLED" = "true" ] || [ "$ENABLED" = "false" ] && pass "enabled: FRITO enabled flag present ($ENABLED)" || fail "enabled: FRITO enabled flag" "expected true/false, got: $ENABLED"

# ═══════════════════════════════════════════════════════════════════
# SECTION 7: Provider Entries
# ═══════════════════════════════════════════════════════════════════
section "Provider Entries"

PROVIDER_COUNT=$(frito_jq '.providers | keys | length')
[ "$PROVIDER_COUNT" -gt 0 ] && pass "providers: $PROVIDER_COUNT configured" || fail "providers: none configured"

for pid in $(frito_jq -r '.providers | keys[]' 2>/dev/null); do
  echo ""
  echo "  $(dim "▸ Provider: $pid")"

  echo "$DISCOVERED_PROVIDERS" | grep -qw "$pid" && pass "$pid: known provider ID" || fail "$pid: known provider ID"

  for sub in "keys" "model" "tier"; do
    if frito_jq -e ".providers.$pid | has(\"$sub\")" >/dev/null 2>&1; then
      pass "$pid: has .$sub"
    else
      fail "$pid: has .$sub"
    fi
  done

  KEYS_TYPE=$(frito_jq -r ".providers.$pid.keys | type" 2>/dev/null || echo "missing")
  [ "$KEYS_TYPE" = "array" ] && pass "$pid: .keys is array" || fail "$pid: .keys type" "$KEYS_TYPE"

  KEY_CNT=$(frito_jq ".providers.$pid.keys | length" 2>/dev/null || echo "0")
  [ "$KEY_CNT" -gt 0 ] && pass "$pid: has $KEY_CNT key(s)" || fail "$pid: has keys"

  all_keys_valid=true
  for idx in $(seq 0 $((KEY_CNT - 1))); do
    kval=$(frito_jq -r ".providers.$pid.keys[$idx]" 2>/dev/null || echo "")
    if [ -n "$kval" ] && [ "$kval" != "null" ] && [ ${#kval} -gt 5 ]; then
      pass "$pid: key[$idx] valid (${#kval} chars)"
    else
      fail "$pid: key[$idx] valid" "empty or too short"
      all_keys_valid=false
    fi
  done

  UNIQUE_KEYS=$(frito_jq -r ".providers.$pid.keys[]" 2>/dev/null | sort -u | wc -l | tr -d ' ')
  [ "$UNIQUE_KEYS" -eq "$KEY_CNT" ] && pass "$pid: no duplicate keys" || fail "$pid: duplicate keys" "$UNIQUE_KEYS unique / $KEY_CNT total"

  MODEL_VAL=$(frito_jq -r ".providers.$pid.model" 2>/dev/null || echo "")
  [ -n "$MODEL_VAL" ] && [ "$MODEL_VAL" != "null" ] && pass "$pid: model set ($MODEL_VAL)" || fail "$pid: model set"

  TIER_VAL=$(frito_jq -r ".providers.$pid.tier" 2>/dev/null || echo "")
  VALID_TIERS="permanent temporary trial free paid credits"
  if echo "$VALID_TIERS" | grep -qw "$TIER_VAL"; then
    pass "$pid: tier valid ($TIER_VAL)"
  else
    fail "$pid: tier valid" "got: $TIER_VAL"
  fi

  # AUTO-SENSED key-format validation. The expected key prefix(es) come from the
  # agent's manifest (`ami --introspect .providers[].keyPrefixes`) — nothing is
  # hardcoded. A configured REAL key must validate (pass/fail). A placeholder/empty
  # key means we simply don't have that provider's key → skip (the allowed
  # provider-specific, expensive case — can't validate a key we don't have).
  FIRST_KEY=$(frito_jq -r ".providers.$pid.keys[0] // empty" 2>/dev/null || echo "")
  if [ -z "$FIRST_KEY" ] || [ "$FIRST_KEY" = "null" ] || echo "$FIRST_KEY" | grep -q "^YOUR_"; then
    skip "$pid: key format" "no key configured (provider-specific)"
  else
    PREFIXES=$(echo "$INTRO_JSON" | jq -r --arg id "$pid" '.providers[]? | select(.id==$id) | .keyPrefixes[]?' 2>/dev/null || true)
    if [ -z "$PREFIXES" ]; then
      # Provider advertises no distinctive prefix → generic sanity: a real key is a
      # reasonably-long token with no whitespace.
      if [ "${#FIRST_KEY}" -ge 16 ] && ! echo "$FIRST_KEY" | grep -q '[[:space:]]'; then
        pass "$pid: key format (generic, len ${#FIRST_KEY})"
      else
        fail "$pid: key format" "len ${#FIRST_KEY} or contains whitespace"
      fi
    else
      MATCHED=0
      while IFS= read -r p; do
        [ -n "$p" ] && echo "$FIRST_KEY" | grep -q "^$p" && MATCHED=1
      done <<< "$PREFIXES"
      if [ "$MATCHED" = "1" ]; then
        pass "$pid: key format matches manifest prefix ($(echo "$PREFIXES" | tr '\n' '|' | sed 's/|$//'))"
      elif [ "${#FIRST_KEY}" -ge 16 ] && ! echo "$FIRST_KEY" | grep -q '[[:space:]]'; then
        # The manifest keyPrefixes list is a best-effort hint and can be incomplete
        # (e.g. google also issues AQ.* keys, not just AIzaSy). A real, plausible key
        # (long, no whitespace) that doesn't match a listed prefix should still PASS
        # via the generic sanity check rather than fail on an incomplete prefix list.
        pass "$pid: key format (generic, len ${#FIRST_KEY}; prefix not in manifest list)"
      else
        fail "$pid: key format" "key ${FIRST_KEY:0:6}… not a plausible key (len ${#FIRST_KEY}/whitespace)"
      fi
    fi
  fi
done

# ═══════════════════════════════════════════════════════════════════
# SECTION 8: File Permissions (only when reading from a file)
# ═══════════════════════════════════════════════════════════════════
section "File Permissions"

if [ -z "${FRITO_JSON:-}" ] && [ -f "$FRITO_CONFIG" ]; then
  PERMS=$(stat -c%a "$FRITO_CONFIG" 2>/dev/null || stat -f%OLp "$FRITO_CONFIG" 2>/dev/null || echo "unknown")
  [ "$PERMS" = "600" ] && pass "perms: 600 (owner rw only)" || fail "perms: 600" "got: $PERMS"

  OWNER=$(stat -c%U "$FRITO_CONFIG" 2>/dev/null || stat -f%Su "$FRITO_CONFIG" 2>/dev/null || echo "unknown")
  [ "$OWNER" = "$(whoami)" ] && pass "perms: owned by current user ($OWNER)" || fail "perms: owner" "$OWNER"

  if [ "$PERMS" != "unknown" ]; then
    WORLD_READ=$(echo "$PERMS" | tail -c 2)
    [ "$WORLD_READ" -eq 0 ] 2>/dev/null && pass "perms: not world-readable" || fail "perms: not world-readable" "last digit: $WORLD_READ"
  fi

  CONFIG_DIR=$(dirname "$FRITO_CONFIG")
  [ -d "$CONFIG_DIR" ] && pass "perms: parent dir exists ($CONFIG_DIR)" || fail "perms: parent dir"
  [ -w "$CONFIG_DIR" ] && pass "perms: parent dir writable" || fail "perms: parent dir writable"
else
  pass "perms: config via env var (no file on disk)"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 9: Config Completeness
# ═══════════════════════════════════════════════════════════════════
section "Config Completeness"

TOTAL_KEYS=0
for pid in $(frito_jq -r '.providers | keys[]' 2>/dev/null); do
  kc=$(frito_jq ".providers.$pid.keys | length" 2>/dev/null || echo "0")
  TOTAL_KEYS=$((TOTAL_KEYS + kc))
done
[ "$TOTAL_KEYS" -gt 0 ] && pass "completeness: $TOTAL_KEYS total API keys" || fail "completeness: no keys"
[ "$TOTAL_KEYS" -ge 3 ] && pass "completeness: ≥3 keys for redundancy" || skip "completeness: redundancy" "$TOTAL_KEYS keys"

MODELS_SET=0
for pid in $(frito_jq -r '.providers | keys[]' 2>/dev/null); do
  m=$(frito_jq -r ".providers.$pid.model" 2>/dev/null || echo "")
  [ -n "$m" ] && [ "$m" != "null" ] && MODELS_SET=$((MODELS_SET + 1))
done
[ "$MODELS_SET" -eq "$PROVIDER_COUNT" ] && pass "completeness: all $MODELS_SET providers have models" || fail "completeness: models" "$MODELS_SET/$PROVIDER_COUNT"

for field in $(frito_jq -r 'keys[]' 2>/dev/null); do
  EXPECTED_FIELDS="enabled quality referenceProvider referenceModel providers"
  if echo "$EXPECTED_FIELDS" | grep -qw "$field"; then
    pass "completeness: .$field is expected"
  else
    skip "completeness: .$field is unexpected" "extra field"
  fi
done

# ═══════════════════════════════════════════════════════════════════
# SECTION 10: Config Round-Trip
# ═══════════════════════════════════════════════════════════════════
section "Config Round-Trip"

ORIGINAL=$(frito_jq '.')
RESERIALIZED=$(echo "$ORIGINAL" | jq '.')
if [ "$RESERIALIZED" = "$ORIGINAL" ]; then
  pass "round-trip: jq parse/serialize stable"
else
  fail "round-trip: jq parse/serialize"
fi

for pid in $(frito_jq -r '.providers | keys[]' 2>/dev/null); do
  ORIG_KEY=$(frito_jq -r ".providers.$pid.keys[0]" 2>/dev/null || echo "")
  RT_KEY=$(echo "$RESERIALIZED" | jq -r ".providers.$pid.keys[0]" 2>/dev/null || echo "")
  [ "$ORIG_KEY" = "$RT_KEY" ] && pass "round-trip/$pid: key preserved" || fail "round-trip/$pid: key"
done

summary
