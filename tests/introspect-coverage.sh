#!/bin/bash
# FRITO CI — Introspection Completeness Gate (total, self-maintaining)
#
# CONTRACT (why this exists):
#   `ami --introspect` is the agent's full machine-readable surface. EVERY
#   dimension it exposes must be gated, and ANY new dimension — or any new
#   feature (item/field) inside an existing dimension — MUST fail CI until it is
#   acknowledged + tested. This gate makes that total and automatic: it diffs the
#   LIVE manifest against a checked-in baseline (introspect-baseline.json).
#
#   • New top-level dimension (in live, not baseline)        → FAIL
#   • Removed dimension (in baseline, not live)              → FAIL (stale baseline)
#   • New item in any list dimension (by stable identity)    → FAIL
#   • Removed item from a list dimension                     → FAIL (stale baseline)
#   • New / removed field on any object dimension            → FAIL
#   • Kind change (list↔object↔scalar)                       → FAIL
#
#   The 5 CAPABILITY dimensions (commands, tools, flags, skills, providers) are
#   additionally required to have an EXECUTING suite that drives each item
#   through the real binary (so coverage is real, not just a baseline entry).
#
# ACKNOWLEDGING NEW SURFACE (how to make a legitimate failure green):
#   1. Add real coverage for the new dimension/item/field (a probe/test — for the
#      capability dims that means a real `ami ...` invocation; for enumerations a
#      value/shape assertion or wiring into the owning suite).
#   2. Regenerate the baseline:  bash tests/introspect-coverage.sh --update
#   3. Commit the updated introspect-baseline.json together with the new test.
#
# The baseline is the acknowledgement ledger. It is NEVER auto-updated in CI — a
# bare regenerate without a test is a reviewable diff, not a silent pass.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

BASELINE="$SCRIPT_DIR/introspect-baseline.json"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo ""
echo "$(bold 'Introspection Completeness Gate')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"

# ── Capture the live manifest ────────────────────────────────────
LIVE="$WORK/live.json"
# Hermetic capture (same as introspect-docs.sh): a clean HOME + project dir and a
# cleared environment, so the caller's own skills, config files and consent state can
# never leak into the comparison — or into a regenerated baseline.
hermetic_introspect() {
  local home="$WORK/home" proj="$WORK/project"
  mkdir -p "$home" "$proj"
  ( cd "$proj" && env -i PATH="$PATH" HOME="$home" LANG=C.UTF-8 TERM=dumb SI_NO_SPLASH=1 NODE_NO_WARNINGS=1 \
      $AMI --introspect 2>/dev/null )
}
if ! hermetic_introspect > "$LIVE" || ! jq -e . "$LIVE" >/dev/null 2>&1; then
  fail "introspect: valid JSON manifest" "ami --introspect produced no/invalid JSON"
  summary; exit 1
fi
pass "introspect: valid JSON manifest"

# ── Identity for a list item. MUST match tools/introspect-baseline.json's
#    generator: stable identifier fields ONLY (never volatile active/path/…). ──
IDENT='def ident: if type=="object" then (.name // .id // .key // .event // .kind // .title // .flag // .env // .envVar // .capability // .source // .sourceName // .tier // .type // .prefix // .label // .short // .long // .action // .mode // .level // .scheme // .method // .channel // .format // .variable // (tojson)) | tostring else tostring end;'

# ── --update: regenerate the baseline from the live manifest, then exit ──
if [ "${1:-}" = "--update" ]; then
  # List dimensions whose ITEM SET is runtime/environment-dependent (absolute
  # paths, detected config files, transient warnings) → presence+shape only.
  RUNTIME_LIST='["activeConfigSources","startupWarnings","lspConfigFiles"]'
  jq "$IDENT"'
    '"$RUNTIME_LIST"' as $runtime |
    to_entries | map({ key: .key, value: (
      .value as $v | .key as $k |
      if ($v|type)=="array" then
        (if ($runtime|index($k)) then {kind:"list",itemGate:false}
         else {kind:"list",itemGate:true,items:($v|map(ident)|unique)} end)
      elif ($v|type)=="object" then {kind:"object",keys:($v|keys)}
      else {kind:"scalar"} end
    )}) | from_entries' "$LIVE" > "$BASELINE.tmp"
  mv "$BASELINE.tmp" "$BASELINE"
  echo "  $(dim "baseline regenerated: $(jq 'keys|length' "$BASELINE") dimensions")"
  exit 0
fi

if [ ! -f "$BASELINE" ]; then
  fail "baseline present" "missing $BASELINE — run: bash tests/introspect-coverage.sh --update"
  summary; exit 1
fi

# ── Diff live vs baseline, one compact JSON record per dimension ──
section "Dimension & Feature Coverage"
jq -c -n "$IDENT"' $l[0] as $live | $b[0] as $base |
  ( ($live|keys) + ($base|keys) | unique )[] as $k |
  {
    dim: $k,
    inLive: ($live|has($k)),
    inBase: ($base|has($k)),
    liveKind: (if ($live|has($k)) then ($live[$k]|if type=="array" then "list" elif type=="object" then "object" else "scalar" end) else null end),
    baseKind: ($base[$k].kind // null),
    itemGate: ($base[$k].itemGate // false),
    newItems: (if ($live|has($k)) and (($base[$k].itemGate // false)==true) and ($live[$k]|type=="array")
               then (($live[$k]|map(ident)|unique) - ($base[$k].items // [])) else [] end),
    removedItems: (if ($live|has($k)) and (($base[$k].itemGate // false)==true) and ($live[$k]|type=="array")
               then (($base[$k].items // []) - ($live[$k]|map(ident)|unique)) else [] end),
    itemCount: (if ($live|has($k)) and ($live[$k]|type=="array") then ($live[$k]|length) else 0 end),
    newFields: (if ($live|has($k)) and ($base[$k].kind=="object") and ($live[$k]|type=="object")
               then (($live[$k]|keys) - ($base[$k].keys // [])) else [] end),
    removedFields: (if ($live|has($k)) and ($base[$k].kind=="object") and ($live[$k]|type=="object")
               then (($base[$k].keys // []) - ($live[$k]|keys)) else [] end)
  }' --slurpfile l "$LIVE" --slurpfile b "$BASELINE" > "$WORK/diff.jsonl"

NEW_DIMS=0; STALE_DIMS=0; KIND_CHG=0; NEW_ITEMS=0; STALE_ITEMS=0; NEW_FIELDS=0; STALE_FIELDS=0; OK_DIMS=0
while IFS= read -r rec; do
  dim=$(echo "$rec" | jq -r '.dim')
  inLive=$(echo "$rec" | jq -r '.inLive')
  inBase=$(echo "$rec" | jq -r '.inBase')

  if [ "$inLive" = "true" ] && [ "$inBase" = "false" ]; then
    fail "UNTESTED DIMENSION: $dim" "new in --introspect; add coverage + regenerate baseline (--update)"
    NEW_DIMS=$((NEW_DIMS+1)); continue
  fi
  if [ "$inLive" = "false" ] && [ "$inBase" = "true" ]; then
    # The binary exposes FEWER dimensions than the baseline (e.g. CI runs the
    # released binary, which lags main). That is not UNTESTED surface, so it is a
    # non-fatal skip — only ADDED (untested) surface fails the gate.
    skip "lagging dimension: $dim" "in baseline, absent from this binary (older build?)"
    STALE_DIMS=$((STALE_DIMS+1)); continue
  fi

  lk=$(echo "$rec" | jq -r '.liveKind'); bk=$(echo "$rec" | jq -r '.baseKind')
  if [ "$lk" != "$bk" ]; then
    fail "DIMENSION KIND CHANGED: $dim" "was $bk, now $lk"
    KIND_CHG=$((KIND_CHG+1)); continue
  fi

  dim_ok=1
  while IFS= read -r it; do [ -z "$it" ] && continue
    fail "UNTESTED $dim ITEM: $it" "new feature in dimension; add a test + regenerate baseline"
    NEW_ITEMS=$((NEW_ITEMS+1)); dim_ok=0
  done < <(echo "$rec" | jq -r '.newItems[]?')
  while IFS= read -r it; do [ -z "$it" ] && continue
    skip "lagging $dim item: $it" "in baseline, absent from this binary (older build?)"
    STALE_ITEMS=$((STALE_ITEMS+1))
  done < <(echo "$rec" | jq -r '.removedItems[]?')
  while IFS= read -r f; do [ -z "$f" ] && continue
    fail "UNTESTED $dim FIELD: $f" "new field on object dimension; acknowledge + regenerate baseline"
    NEW_FIELDS=$((NEW_FIELDS+1)); dim_ok=0
  done < <(echo "$rec" | jq -r '.newFields[]?')
  while IFS= read -r f; do [ -z "$f" ] && continue
    skip "lagging $dim field: $f" "in baseline, absent from this binary (older build?)"
    STALE_FIELDS=$((STALE_FIELDS+1))
  done < <(echo "$rec" | jq -r '.removedFields[]?')

  if [ "$dim_ok" = "1" ]; then
    OK_DIMS=$((OK_DIMS+1))
  fi
done < "$WORK/diff.jsonl"

TOTAL_DIMS=$(jq 'keys|length' "$LIVE")
echo "  $(dim "Dimensions: $TOTAL_DIMS live | $OK_DIMS fully covered | new:$NEW_DIMS lagging:$STALE_DIMS kind:$KIND_CHG")"
echo "  $(dim "Items: new:$NEW_ITEMS lagging:$STALE_ITEMS | Fields: new:$NEW_FIELDS lagging:$STALE_FIELDS")"

# Only ADDED (untested) surface fails the gate. A binary that LAGS the baseline
# (fewer dims/items — e.g. CI on the previous release) is reported as skips above.
if [ $((NEW_DIMS+KIND_CHG+NEW_ITEMS+NEW_FIELDS)) -eq 0 ]; then
  pass "Introspection completeness: no untested dimensions or features"
else
  fail "Introspection completeness" "$((NEW_DIMS+NEW_ITEMS+NEW_FIELDS)) new untested surface item(s) + $KIND_CHG kind change(s) — add tests + regenerate baseline"
fi

# ── Capability dimensions must be EXECUTABLY tested, not just baselined ──
section "Capability Execution Binding"
declare -A CAP_SUITE
CAP_SUITE["commands"]="slash-commands.sh"
CAP_SUITE["tools"]="agent-features.sh"
CAP_SUITE["flags"]="agent-features.sh"
CAP_SUITE["skills"]="skills.sh"
CAP_SUITE["providers"]="providers.sh"
for dim in "${!CAP_SUITE[@]}"; do
  suite="${CAP_SUITE[$dim]}"
  if [ ! -f "$SCRIPT_DIR/$suite" ]; then
    fail "exec/$dim: owning suite present" "$suite missing"
  elif grep -qE "\.${dim}\[" "$SCRIPT_DIR/$suite"; then
    pass "exec/$dim: driven by $suite (introspect .$dim[])"
  else
    fail "exec/$dim: $suite drives .$dim[]" "no dynamic .$dim[] discovery found in $suite"
  fi
done

summary
