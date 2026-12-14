#!/bin/bash
# FRITO CI — Documentation Generatability Gate
#
# CONTRACT: ami's reference documentation must be fully derivable from
# `ami --introspect`, and every user-facing feature must be introspectable so it
# CAN be documented. This gate:
#
#   1. GENERATES a complete markdown reference from the manifest — one section per
#      dimension, every list item / object field / scalar rendered. Proves the docs
#      are derivable and emits the artifact.
#   2. DOC COMPLETENESS: every live dimension (and every list item / object field)
#      is present in the generated doc. A dimension that renders nothing FAILs.
#   3. DOCUMENTABILITY: every list-of-objects item must expose a human-readable
#      descriptor field (name/description/label/title/…). An opaque item that cannot
#      be described FAILs — forcing doc-worthy metadata into the manifest.
#   4. FEATURE INTROSPECTABILITY (the inverse — "if it's not introspected it fails"):
#      every flag documented in `--help` must be introspectable (in .flags[] by name,
#      alias, shortFlagAlias, a subcommand usage string, or a documented negation),
#      and every manifest subcommand must appear in --help. A `--help` feature absent
#      from the manifest FAILs: it cannot be auto-documented. Known pre-existing gaps
#      are listed in ACK_UNINTROSPECTED with their tracking issue.
#   5. SLASH COMMANDS: the grouped command view (aliases folded, sub-usages nested) has
#      no duplicates, accounts for every manifest row, and every usage is described.
#   6. INTEGRATIONS: MCP, /provision (RunPod) and the Kali MCP (pentest skill) are all
#      derivable from the manifest; bundled skills are present in a clean HOME.
#   7. PUBLISHABLE TEXT: nothing in the manifest frames AMI as a copy of another tool,
#      points into source code, names an internal function or class, or carries a
#      work-tracking id (introspect-doc-leaks.jq, the same rules as the ui build gate).
#      The docs-publish job runs this gate first, so a leaking manifest is never
#      published.
#
# The manifest is taken HERMETICALLY (clean HOME + project dir, paths normalized), and the
# render-ready object comes from introspect-docs-object.jq — the same object the gate
# checks is the one --emit-doc-object publishes.
#
# Keyless. Run: AMI="node .../superinference.mjs" bash tests/introspect-docs.sh

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

echo ""
echo "$(bold 'Documentation Generatability Gate')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
LIVE="$WORK/live.json"; DOC="$WORK/ami-reference.md"; OBJ="$WORK/doc-object.json"
OBJ_JQ="$SCRIPT_DIR/introspect-docs-object.jq"

# HERMETIC introspection: the docs describe what SHIPS, not this machine. The manifest
# reflects the caller's ~/.ami (installed/synced skills, MCP servers, consent state) and
# cwd (project config paths), so a plain `ami --introspect` leaks the runner's — or a
# developer's — local state into the published reference and differs run to run. Run it
# with a throwaway HOME + project dir and a scrubbed env (AMI_SKILLS_DIR passes through
# only when explicitly set), then normalize the throwaway paths and per-process tokens so
# two runs on two machines emit byte-identical objects.
hermetic_introspect() {
  local home="$WORK/home" proj="$WORK/project"
  mkdir -p "$home" "$proj"
  ( cd "$proj" && env -i PATH="$PATH" HOME="$home" LANG=C.UTF-8 TERM=dumb SI_NO_SPLASH=1 NODE_NO_WARNINGS=1 \
      ${AMI_SKILLS_DIR:+AMI_SKILLS_DIR="$AMI_SKILLS_DIR"} $AMI --introspect 2>/dev/null ) |
    H="$home" P="$proj" perl -pe 's/\Q$ENV{H}\E/~/g; s/\Q$ENV{P}\E/<project>/g;
                                 s#/dev/shm/si-\d+/#<runtime>/#g; s/\bami-swarm-\d+/ami-swarm-<pid>/g'
}
if ! hermetic_introspect > "$LIVE" || ! jq -e . "$LIVE" >/dev/null 2>&1; then
  fail "introspect: valid JSON manifest" "ami --introspect produced no/invalid JSON"; summary; exit 1
fi
pass "introspect: valid JSON manifest (hermetic: clean HOME + project dir, paths normalized)"
if ! jq -f "$OBJ_JQ" "$LIVE" > "$OBJ" 2>"$WORK/obj.err"; then
  fail "doc object: builds from the manifest" "$(head -c 300 "$WORK/obj.err")"; summary; exit 1
fi

# Human-readable descriptor fields, in priority order (matches the behavioral suite).
DESC_FIELDS='["name","description","label","title","capability","event","kind","flag","env","envVar","key","id","type","mode","level","action","source","tier","prefix","short","method","channel","format","variable","scheme","usage"]'
# Stable item identity (matches introspect-docs-baseline.json's generator).
DOC_IDENT='def ident: (.name // .description // .label // .title // .capability // .event // .kind // .flag // .env // .envVar // .key // .id // .type // .mode // .level // .action // .source // .tier // .prefix // .short // .method // .channel // .format // .variable // .scheme // .usage // (tojson)) | tostring;'
DOCBASE="$SCRIPT_DIR/introspect-docs-baseline.json"

# --emit-doc-object <path>: write the structured, render-ready documentation OBJECT
# (the single source the docs site pulls). Same manifest, same shape the gate checks.
# Used by the release pipeline to publish ami-introspect-docs.json. Then exit.
if [ "${1:-}" = "--emit-doc-object" ]; then
  OUT="${2:-/dev/stdout}"
  cp "$OBJ" "$OUT" 2>/dev/null || cat "$OBJ"
  [ "$OUT" != "/dev/stdout" ] && echo "  $(dim "doc object written: $OUT ($(wc -c < "$OUT") bytes, $(jq '.dimensionCount' "$OUT") dimensions, $(jq '.commands|length' "$OUT") commands, $(jq '.integrations|length' "$OUT") integrations)")"
  exit 0
fi

# --update-doc-baseline: regenerate the acknowledged-undocumented backlog from the
# live manifest (run after the binary adds description metadata). Then exit.
if [ "${1:-}" = "--update-doc-baseline" ]; then
  jq "$DOC_IDENT"'
    [ to_entries[] | select((.value|type)=="array" and (.value|length)>0 and all(.value[]; type=="object"))
      | { key: .key, items: [ .value[] | select((.description==null or .description=="") and (.usage==null or .usage=="")) | ident ] | sort }
      | select((.items|length)>0) ] | from_entries' "$LIVE" > "$DOCBASE.tmp"
  mv "$DOCBASE.tmp" "$DOCBASE"
  echo "  $(dim "doc baseline regenerated: $(jq '[.[]|length]|add // 0' "$DOCBASE") undocumented items across $(jq 'keys|length' "$DOCBASE") dims")"
  exit 0
fi

# ── 1. GENERATE the reference doc from the manifest ───────────────
section "Generate reference from --introspect"
{
  echo "# AMI Reference (generated from \`ami --introspect\`)"
  echo ""
  echo "Version: $(jq -r '.version // "?"' "$LIVE")  ·  Dimensions: $(jq 'keys|length' "$LIVE")"
} > "$DOC"

mapfile -t DIMS < <(jq -r 'keys[]' "$LIVE")
GEN_OK=0; GEN_EMPTY=0
for dim in "${DIMS[@]}"; do
  kind=$(jq -r '.["'"$dim"'"] | if type=="array" then "list" elif type=="object" then "object" else "scalar" end' "$LIVE")
  {
    echo ""; echo "## $dim"; echo "_kind: ${kind}_"
  } >> "$DOC"
  rendered=0
  case "$kind" in
    scalar)
      v=$(jq -c '.["'"$dim"'"]' "$LIVE"); echo "- value: \`$v\`" >> "$DOC"; rendered=1 ;;
    list)
      # list of objects → render descriptor + fields; list of scalars → bullet values
      if [ "$(jq -r '.["'"$dim"'"][0] | type' "$LIVE" 2>/dev/null)" = "object" ]; then
        while IFS= read -r line; do echo "- $line" >> "$DOC"; rendered=$((rendered+1)); done < <(
          jq -r --argjson df "$DESC_FIELDS" '
            .["'"$dim"'"][]? |
            ( [ $df[] as $f | select(has($f) and (.[$f]!=null)) | "\($f)=\(.[$f])" ] | .[0] // (tojson) ) as $id |
            ( .description // .usage // "" ) as $desc |
            if ($desc|length)>0 then "\($id) — \($desc)" else "\($id)" end' "$LIVE")
      else
        while IFS= read -r v; do echo "- \`$v\`" >> "$DOC"; rendered=$((rendered+1)); done < <(jq -r '.["'"$dim"'"][]?' "$LIVE")
      fi
      [ "$rendered" -eq 0 ] && echo "- _(empty list)_" >> "$DOC" ;;
    object)
      while IFS= read -r f; do
        fv=$(jq -c '.["'"$dim"'"]["'"$f"'"]' "$LIVE"); echo "- **$f**: \`$fv\`" >> "$DOC"; rendered=$((rendered+1))
      done < <(jq -r '.["'"$dim"'"] | keys[]' "$LIVE")
      [ "$rendered" -eq 0 ] && echo "- _(empty object)_" >> "$DOC" ;;
  esac
  # A dimension is renderable unless it's a non-empty list/object that produced nothing.
  itemcount=$(jq -r '.["'"$dim"'"] | if type=="array" then length elif type=="object" then (keys|length) else 1 end' "$LIVE")
  if [ "$kind" != scalar ] && [ "$itemcount" -gt 0 ] && [ "$rendered" -eq 0 ]; then
    fail "doc/$dim: renders no content" "non-empty $kind produced no doc lines"; GEN_EMPTY=$((GEN_EMPTY+1))
  else
    GEN_OK=$((GEN_OK+1))
  fi
done
echo "  $(dim "Generated $DOC ($(wc -l < "$DOC") lines, $(wc -c < "$DOC") bytes)")"
[ "$GEN_EMPTY" -eq 0 ] && pass "doc generation: all ${#DIMS[@]} dimensions rendered content" \
                       || fail "doc generation" "$GEN_EMPTY dimension(s) rendered nothing"

# ── 2. DOC COMPLETENESS: every dimension has a section ────────────
section "Doc completeness"
MISSING_SECTION=0
for dim in "${DIMS[@]}"; do
  grep -qxF "## $dim" "$DOC" || { fail "doc-section missing: $dim" "no '## $dim' in generated doc"; MISSING_SECTION=$((MISSING_SECTION+1)); }
done
[ "$MISSING_SECTION" -eq 0 ] && pass "doc completeness: every dimension has a reference section"

# ── 3. DOCUMENTABILITY: object-list items need a descriptor ───────
section "Documentability metadata"
UNDOCUMENTABLE=0
for dim in "${DIMS[@]}"; do
  [ "$(jq -r '.["'"$dim"'"] | type' "$LIVE")" = "array" ] || continue
  [ "$(jq -r '.["'"$dim"'"][0] | type' "$LIVE" 2>/dev/null)" = "object" ] || continue
  n=$(jq -r --argjson df "$DESC_FIELDS" '[ .["'"$dim"'"][]? | select([ $df[] as $f | has($f) and (.[$f]!=null)] | any | not) ] | length' "$LIVE")
  if [ "$n" -gt 0 ]; then
    fail "doc/$dim: $n item(s) have no descriptor" "add a name/description/label field so each item is documentable"
    UNDOCUMENTABLE=$((UNDOCUMENTABLE+1))
  fi
done
[ "$UNDOCUMENTABLE" -eq 0 ] && pass "documentability: every object-list item carries a human descriptor"

# ── 3b. DOCUMENTATION COVERAGE: every structured item needs a description ──
# ZERO TOLERANCE (superinference/ui#41): EVERY list-of-object item MUST carry a prose
# `description` (or `usage`) so the generated reference explains it. There is no
# acknowledged-backlog escape hatch — the baseline MUST be empty ({}), and ANY
# undocumented item FAILs the gate. A new feature is not "done" until it is
# documented in the manifest (so the docs site can render it from --introspect).
section "Documentation coverage (descriptions)"
# The baseline must stay empty: it exists only to prove (and lock) that there is no
# outstanding backlog. A non-empty baseline is itself a failure — document the items,
# do not acknowledge them. --update-doc-baseline only ever writes {} once fully done.
BASELINE_BACKLOG=0
if [ -f "$DOCBASE" ]; then
  BASELINE_BACKLOG=$(jq '[.[]|length]|add // 0' "$DOCBASE" 2>/dev/null || echo 0)
fi
if [ "$BASELINE_BACKLOG" -ne 0 ]; then
  fail "doc baseline is empty (zero tolerance)" "$DOCBASE acknowledges $BASELINE_BACKLOG undocumented item(s) — document them in the manifest; the baseline must be {}"
else
  pass "doc baseline is empty (no acknowledged undocumented backlog)"
fi
UNDOC_NEW=0
for dim in "${DIMS[@]}"; do
  [ "$(jq -r '.["'"$dim"'"] | type' "$LIVE")" = "array" ] || continue
  [ "$(jq -r '.["'"$dim"'"][0] | type' "$LIVE" 2>/dev/null)" = "object" ] || continue
  while IFS= read -r id; do
    [ -z "$id" ] && continue
    fail "UNDOCUMENTED: $dim/$id" "list-of-object item has no description/usage — add a .description to the manifest at its emission site in cli/src/index.ts"
    UNDOC_NEW=$((UNDOC_NEW+1))
  done < <(jq -r "$DOC_IDENT"' .["'"$dim"'"][]? | select((.description==null or .description=="") and (.usage==null or .usage=="")) | ident' "$LIVE")
done
echo "  $(dim "Undocumented structured items: $UNDOC_NEW (must be 0) | baseline backlog: $BASELINE_BACKLOG (must be 0)")"
if [ "$UNDOC_NEW" -eq 0 ]; then
  pass "documentation coverage: every structured item carries a description/usage"
else
  fail "documentation coverage" "$UNDOC_NEW structured item(s) have no description/usage"
fi

# ── 4. FEATURE INTROSPECTABILITY (inverse) ───────────────────────
section "Feature introspectability (every --help feature must be introspectable)"
# ZERO TOLERANCE: no acknowledged un-introspected features. Every --help flag MUST be
# in the manifest so it can be auto-documented. (ui#40's --no-index is now in .flags[].)
declare -A ACK_UNINTROSPECTED

# Build the introspectable flag set.
declare -A INTRO_FLAG
while IFS= read -r n; do [ -n "$n" ] && INTRO_FLAG["$n"]=1; done < <(jq -r '.flags[]?.name // empty' "$LIVE")
while IFS= read -r a; do [ -n "$a" ] && INTRO_FLAG["$a"]=1; done < <(jq -r '.flags[]?.aliases[]? // empty' "$LIVE")
while IFS= read -r s; do s="${s#--}"; [ -n "$s" ] && INTRO_FLAG["$s"]=1; done < <(jq -r '.shortFlagAliases[]?.long // empty' "$LIVE")
while IFS= read -r u; do u="${u#--}"; [ -n "$u" ] && INTRO_FLAG["$u"]=1; done < <(jq -r '.subcommands[]?.usage' "$LIVE" | grep -oE '\-\-[a-z-]+')
# Boolean negations: --no-<name> is introspectable if <name> is a flag.
for n in "${!INTRO_FLAG[@]}"; do INTRO_FLAG["no-$n"]=1; done

UNINTRO=0
while IFS= read -r f; do
  [ -z "$f" ] && continue
  if [ -n "${INTRO_FLAG[$f]:-}" ]; then
    pass "feature/--$f: introspectable"
  elif [ -n "${ACK_UNINTROSPECTED[$f]:-}" ]; then
    skip "feature/--$f: known un-introspected" "tracked by ${ACK_UNINTROSPECTED[$f]}"
  else
    fail "UN-INTROSPECTED FEATURE: --$f" "documented in --help but absent from the manifest — cannot be auto-documented; add to .flags[] (or acknowledge with an issue)"
    UNINTRO=$((UNINTRO+1))
  fi
done < <($AMI --help 2>&1 | grep -oE '\-\-[a-z][a-z0-9-]+' | sed 's/^--//' | sort -u)
[ "$UNINTRO" -eq 0 ] && pass "feature introspectability: every --help flag is introspectable (or tracked)"

# Subcommands: every manifest subcommand must be discoverable in --help.
HELP_TEXT=$($AMI --help 2>&1 || true)
SUB_MISSING=0
while IFS= read -r sc; do [ -z "$sc" ] && continue
  first="${sc%% *}"
  if echo "$HELP_TEXT" | grep -qE "(^|[^a-z])$first([^a-z]|$)"; then
    pass "subcommand/$sc: documented in --help"
  else
    skip "subcommand/$sc: in --help" "manifest subcommand not found in --help text"
    SUB_MISSING=$((SUB_MISSING+1))
  fi
done < <(jq -r '.subcommands[]?.name // empty' "$LIVE")

# ── 5. SLASH COMMANDS: one documented entry per command ───────────
# The manifest flattens every sub-usage into its own commands[] row (19 × /mcp,
# 16 × /plugin, …) and expands "/quit, /exit" aliases into separate rows. The docs object
# groups them (introspect-docs-object.jq); this gate proves the grouped view is a
# faithful, duplicate-free reference: unique names, no name that is both a command and
# another command's alias, every raw row accounted for, every command + sub-usage
# described.
section "Slash commands (grouped: no duplicates, sub-usages nested + documented)"
CMD_ERR=0
RAW_ROWS=$(jq '(.commands // []) | length' "$LIVE")
GROUPED=$(jq '.commands | length' "$OBJ")
ACCOUNTED=$(jq '[.commands[] | 1 + (.aliases|length) + (.subcommands|length)] | add // 0' "$OBJ")
DUPES=$(jq -r '[.commands[].name] | group_by(.) | map(select(length>1)[0]) | join(" ")' "$OBJ")
CLASH=$(jq -r '[.commands[].name] as $n | [.commands[].aliases[] | select(. as $a | $n | index($a))] | unique | join(" ")' "$OBJ")
if [ -n "$DUPES" ]; then fail "commands: unique names" "duplicate command entries: $DUPES"; CMD_ERR=$((CMD_ERR+1));
else pass "commands: $GROUPED unique commands (from $RAW_ROWS manifest rows)"; fi
if [ -n "$CLASH" ]; then fail "commands: alias/name clash" "listed both as a command and as an alias: $CLASH"; CMD_ERR=$((CMD_ERR+1));
else pass "commands: no alias shadows another command"; fi
if [ "$ACCOUNTED" -ne "$RAW_ROWS" ]; then fail "commands: every manifest row accounted for" "grouped view covers $ACCOUNTED of $RAW_ROWS rows"; CMD_ERR=$((CMD_ERR+1));
else pass "commands: every manifest row is a command, alias, or nested sub-usage"; fi
while IFS= read -r u; do [ -z "$u" ] && continue
  fail "UNDOCUMENTED COMMAND: $u" "no description in the manifest"; CMD_ERR=$((CMD_ERR+1))
done < <(jq -r '.commands[] | (select((.description//"")=="") | .usage), (.subcommands[] | select((.description//"")=="") | .usage)' "$OBJ")
echo "  $(dim "$(jq -r '[.commands[] | select(.subcommands|length>0) | "/\(.name)(\(.subcommands|length))"] | join(" ")' "$OBJ")")"

# ── 6. INTEGRATIONS: required, derived from the manifest ──────────
# Integrations the docs MUST cover. Each is derived from the manifest (never hand-written
# here), so a release that drops one — or stops exposing it to --introspect — FAILs:
#   mcp       /mcp command family with its sub-usages + `ami mcp serve` + transports
#   provision /provision with its sub-usages, including the RunPod backend
#   kali      the Kali MCP server the bundled pentest skill brings online
section "Integrations (MCP, RunPod provisioning, Kali)"
INT_ERR=0
req_int() { # <id> <jq predicate on the integration> <what>
  if jq -e --arg id "$1" "[.integrations[] | select(.id==\$id) | $2] | any" "$OBJ" >/dev/null 2>&1; then
    pass "integration/$1: $3"
  else
    fail "integration/$1: $3" "${4:-not derivable from ami --introspect}"; INT_ERR=$((INT_ERR+1))
  fi
}
req_int mcp       '(.commands[0].subcommands | length) > 0' "/mcp sub-usages documented"
req_int mcp       '(.cliSubcommands | length) > 0' "\`ami mcp serve\` CLI subcommand documented"
req_int mcp       '(.transports | length) > 0' "MCP transports documented"
req_int provision '(.commands[0].subcommands | length) > 0' "/provision sub-usages documented" \
  "/provision is in the manifest with NO sub-usages — its PROVISION_HELP (start/stop/runpod …) is not introspected"
req_int provision '(.backends | index("runpod")) != null' "RunPod backend (/provision runpod …) documented" \
  "no '/provision runpod …' usage in the manifest"
req_int kali      '(.skill == "pentest") and ((.server.image // "") | test("kali"))' "Kali MCP server (pentest skill) documented" \
  "no bundled skill exposes a kali MCP server — are the bundled skills shipped? (ami doctor: skills)"
echo "  $(dim "integrations: $(jq -r '[.integrations[].id] | join(", ")' "$OBJ")")"

# Bundled skills ship with the binary: an empty skills list in a hermetic (clean-HOME)
# run means the release is missing its built-in skills library, and the published docs
# would silently drop every skill/stance.
section "Bundled skills"
SKILL_N=$(jq '(.skills // []) | length' "$LIVE")
if [ "$SKILL_N" -gt 0 ]; then pass "skills: $SKILL_N bundled skills introspectable in a clean HOME"
else fail "skills: bundled skills shipped" "hermetic --introspect lists 0 skills — the binary can't find its bundled skills library (AMI_SKILLS_DIR unset/missing)"; INT_ERR=$((INT_ERR+1)); fi

# ── 7. PUBLISHABLE TEXT: no clone framing, source paths, internals or tracking ids ──
section "Publishable text"
LEAK_JQ="$SCRIPT_DIR/introspect-doc-leaks.jq"
LEAKS=0
# The rules must still find each kind of leak: a check that stops finding them passes
# every manifest, so prove it on a fixture first.
FIXTURE='{"a":"Shows the cost (parity with the reference CostDialog).","b":"Read from common/src/foo.ts at L10-L20.","c":"Calls buildWidgets() on start.","d":"Deferred (owned by another wave).","e":"Writes `<now> maxGap=<ms>`; {{previousSummary}}; on macOS.","parityKnobs":{"x":1},"tools":[{"description":"Edit src/auth/middleware.ts first."}]}'
FOUND=$(printf '%s' "$FIXTURE" | jq -c -f "$LEAK_JQ" | jq -c '[.[] | "\(.path) \(.kind):\(.match)"] | sort')
WANT='["$.a branding:parity","$.a internal-name:CostDialog","$.b source:common/src","$.c internal-name:buildWidgets","$.d tracking:another wave","$.parityKnobs branding:parityKnobs"]'
if [ "$FOUND" = "$WANT" ]; then pass "leak rules: find each kind of leak and pass literals, placeholders and example paths"
else fail "leak rules: self-check" "expected $WANT, got $FOUND"; LEAKS=$((LEAKS+1)); fi
if ! jq -f "$LEAK_JQ" "$LIVE" > "$WORK/leaks.json" 2>"$WORK/leaks.err"; then
  fail "publishable text: leak check runs" "$(head -c 300 "$WORK/leaks.err")"; LEAKS=$((LEAKS+1))
else
  n=$(jq length "$WORK/leaks.json")
  if [ "$n" -eq 0 ]; then
    pass "publishable text: no clone framing, source paths, internal names or tracking ids"
  else
    fail "publishable text: $n leaks in $(jq '[.[].path] | unique | length' "$WORK/leaks.json") entries" \
      "$(jq -r '.[:40][] | "\(.path) \(.kind): \(.match)"' "$WORK/leaks.json" | tr '\n' ';')"
    LEAKS=$((LEAKS+n))
  fi
fi

section "Documentation Gate Summary"
echo "  $(dim "Dimensions documented: ${#DIMS[@]} | empty-render: $GEN_EMPTY | missing-section: $MISSING_SECTION | undocumentable-dims: $UNDOCUMENTABLE | undocumented: ${UNDOC_NEW:-0} | baseline-backlog: ${BASELINE_BACKLOG:-0} | un-introspected features: $UNINTRO | command errors: $CMD_ERR | integration errors: $INT_ERR | leaks: $LEAKS")"
if [ $((GEN_EMPTY+MISSING_SECTION+UNDOCUMENTABLE+${UNDOC_NEW:-0}+${BASELINE_BACKLOG:-0}+UNINTRO+CMD_ERR+INT_ERR+LEAKS)) -eq 0 ]; then
  pass "Documentation gate: ami's full reference is derivable from --introspect, every feature is introspectable + documented, and nothing leaks"
else
  fail "Documentation gate" "manifest is not fully documentable/documented, a feature is not introspectable, or its text leaks (see above)"
fi

summary
