#!/bin/bash
# FRITO CI — Introspection BEHAVIORAL Suite (every dimension, every feature)
#
# The completeness gate (introspect-coverage.sh) guarantees no dimension/feature
# is silently ADDED. This suite goes further: it asserts the BEHAVIOR of every
# item of every dimension the binary exposes — or records, per item, a specific
# reason it is not black-box observable (so nothing is silently skipped).
#
# CONTRACT (how coverage is enforced):
#   • Every dimension present in `ami --introspect` MUST have a handler function
#     named  behave__<dimension>  (defined in tests/introspect-behavior/*.sh).
#     A live dimension with no handler → FAIL.
#   • Each handler MUST report on EVERY live item/field of its dimension via one of:
#         bh_pass   <dim> <item> "<what behavior was verified>"
#         bh_fail   <dim> <item> "<why the behavior is wrong>"
#         bh_untestable <dim> <item> "<why not black-box observable + where it IS covered>"
#     A live item/field a handler never reports on → FAIL (UNREPORTED).
#   • So adding an item to a dimension, or a new dimension, forces real coverage
#     (or an explicit, reviewed untestable-reason) before CI goes green.
#
# Handlers are keyless by default (they assert via `ami --introspect` consistency,
# CLI flag acceptance, and other black-box observations). Items whose behavior is
# only observable inside the engine (event emission, internal taxonomies) are
# marked untestable with a pointer to the white-box e2e that covers them in the
# ui repo (common/test/*).

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

echo ""
echo "$(bold 'Introspection Behavioral Suite')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"

# ── Capture the live manifest once; handlers read it via the helpers below. ──
export BH_LIVE="$(mktemp -t bh-live-XXXXXX.json)"
cleanup_bh() { rm -f "$BH_LIVE"; rm -rf "${BH_CWD:-/nonexistent-bh-cwd}"; }
trap cleanup_bh EXIT
if ! $AMI --introspect > "$BH_LIVE" 2>/dev/null || ! jq -e . "$BH_LIVE" >/dev/null 2>&1; then
  fail "introspect: valid JSON manifest" "ami --introspect produced no/invalid JSON"
  summary; exit 1
fi
pass "introspect: valid JSON manifest"

# ── Stable list-item identity — MUST match introspect-baseline.json's generator. ──
BH_IDENT='def ident: if type=="object" then (.name // .id // .key // .event // .kind // .title // .flag // .env // .envVar // .capability // .source // .sourceName // .tier // .type // .prefix // .label // .short // .long // .action // .mode // .level // .scheme // .method // .channel // .format // .variable // (tojson)) | tostring else tostring end;'

# ── Handler-facing helpers ───────────────────────────────────────
# Echo the stable identities of a list dimension's items, one per line.
bh_list_items() { jq -r "$BH_IDENT"' (.["'"$1"'"] // []) | map(ident) | unique[]' "$BH_LIVE"; }
# Echo an object dimension's field names, one per line.
bh_object_fields() { jq -r '(.["'"$1"'"] // {}) | keys[]' "$BH_LIVE"; }
# Echo a scalar dimension's value.
bh_scalar() { jq -r '.["'"$1"'"]' "$BH_LIVE"; }
# Echo the raw JSON of a dimension (for handlers that need full item objects).
bh_raw() { jq -c '.["'"$1"'"]' "$BH_LIVE"; }
# Echo the full item object whose identity == $2, for list dimension $1.
bh_item_obj() { jq -c "$BH_IDENT"' (.["'"$1"'"] // []) | map(select((ident)=="'"$2"'"))[0] // {}' "$BH_LIVE"; }

declare -A BH_REPORTED      # "dim/item" -> pass|fail|untestable
BH_TESTED=0; BH_UNTESTABLE=0; BH_FAILED=0

bh_pass() { BH_REPORTED["$1/$2"]=pass; BH_TESTED=$((BH_TESTED+1)); pass "beh/$1/$2: $3"; }
bh_fail() { BH_REPORTED["$1/$2"]=fail; BH_FAILED=$((BH_FAILED+1)); fail "beh/$1/$2" "$3"; }
bh_untestable() { BH_REPORTED["$1/$2"]=untestable; BH_UNTESTABLE=$((BH_UNTESTABLE+1)); skip "beh/$1/$2 (untestable)" "$3"; }

# ── Load dimension handlers ──────────────────────────────────────
# BH_HANDLER_FILE=<file>  → source only that handler file (isolated validation of
#                           one agent's output; avoids half-written sibling files).
# Default: source every tests/introspect-behavior/*.sh.
HANDLER_DIR="$SCRIPT_DIR/introspect-behavior"
if [ -n "${BH_HANDLER_FILE:-}" ]; then
  [ -e "$BH_HANDLER_FILE" ] && source "$BH_HANDLER_FILE"
elif [ -d "$HANDLER_DIR" ]; then
  for f in "$HANDLER_DIR"/*.sh; do [ -e "$f" ] && source "$f"; done
fi

# Run every handler from a scratch working dir: handlers drive the binary with env
# values like AMI_DEBUG_FILE=1, which writes a log to ./1 — never into this repo.
# BH_ORIG_CWD is where $BH_LIVE above was captured from (this repo's checkout) —
# behave__repository needs it to read the SAME git remote --introspect saw,
# since $PWD from here on is the scratch dir, which has no git remote at all.
export BH_ORIG_CWD="$PWD"
BH_CWD="$(mktemp -d -t bh-cwd-XXXXXX)"
cd "$BH_CWD"

# ── Dispatch: every live dimension must have a handler ───────────
# BH_ONLY="dim1 dim2 …"  → restrict to these dimensions (isolated validation).
section "Behavioral coverage per dimension"
NO_HANDLER=0
if [ -n "${BH_ONLY:-}" ]; then
  mapfile -t LIVE_DIMS < <(jq -r 'keys[]' "$BH_LIVE" | grep -Fxf <(printf '%s\n' $BH_ONLY))
else
  mapfile -t LIVE_DIMS < <(jq -r 'keys[]' "$BH_LIVE")
fi
for dim in "${LIVE_DIMS[@]}"; do
  if declare -F "behave__$dim" >/dev/null 2>&1; then
    "behave__$dim" || true
  else
    fail "NO BEHAVIORAL HANDLER: $dim" "add behave__$dim() in tests/introspect-behavior/*.sh"
    NO_HANDLER=$((NO_HANDLER+1))
  fi
done

# ── Coverage cross-check: every live item/field must have been reported ──
section "Per-item coverage cross-check"
UNREPORTED=0
for dim in "${LIVE_DIMS[@]}"; do
  kind=$(jq -r '.["'"$dim"'"] | if type=="array" then "list" elif type=="object" then "object" else "scalar" end' "$BH_LIVE")
  case "$kind" in
    list)
      while IFS= read -r it; do [ -z "$it" ] && continue
        if [ -z "${BH_REPORTED["$dim/$it"]:-}" ]; then
          fail "UNREPORTED $dim ITEM: $it" "handler behave__$dim did not report on this item"
          UNREPORTED=$((UNREPORTED+1))
        fi
      done < <(bh_list_items "$dim") ;;
    object)
      while IFS= read -r fld; do [ -z "$fld" ] && continue
        if [ -z "${BH_REPORTED["$dim/$fld"]:-}" ]; then
          fail "UNREPORTED $dim FIELD: $fld" "handler behave__$dim did not report on this field"
          UNREPORTED=$((UNREPORTED+1))
        fi
      done < <(bh_object_fields "$dim") ;;
    scalar)
      if [ -z "${BH_REPORTED["$dim/@value"]:-}" ]; then
        fail "UNREPORTED $dim VALUE" "handler behave__$dim did not report on the scalar value"
        UNREPORTED=$((UNREPORTED+1))
      fi ;;
  esac
done

section "Behavioral Summary"
echo "  $(dim "Dimensions: ${#LIVE_DIMS[@]} live | no-handler: $NO_HANDLER")"
echo "  $(dim "Items: tested(pass): $BH_TESTED | untestable(documented): $BH_UNTESTABLE | failed: $BH_FAILED | unreported: $UNREPORTED")"
if [ $((NO_HANDLER+UNREPORTED)) -eq 0 ]; then
  pass "Behavioral completeness: every dimension handled, every item reported"
else
  fail "Behavioral completeness" "$NO_HANDLER dimension(s) without a handler, $UNREPORTED item(s) unreported"
fi

summary
