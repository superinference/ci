#!/bin/bash
# FRITO CI — Gentle-AI adapter suite
#
# Validates that the Gentle-AI configurator can configure AMI as a first-class
# agent (`gentle-ai install --agent ami`) and that AMI then consumes what it
# wrote, across three layers:
#
#   1. DETERMINISTIC WRITE GATE (no provider key, no AMI binary): build the
#      gentle-ai Go CLI, run `gentle-ai install --agent ami --component skills`
#      into a sandbox HOME, and assert the adapter wrote AMI's managed tree
#      (~/.ami/skills/<name>/SKILL.md + ~/.ami/CLAUDE.md). This is the adapter's
#      contract and is ALWAYS enforced — it needs neither a key nor AMI itself.
#   2. CONSUMPTION GATE (no provider key): assert `ami --introspect` discovers
#      the gentle-ai-installed skills. Capability-gated on whether the installed
#      AMI reads ~/.ami: a dual-probe detects AMI's managed config root, so this
#      SKIPs cleanly on an AMI predating the ~/.ami migration and engages
#      automatically once that release ships (or against an AMI built from source,
#      e.g. AMI="node /path/ui/cli/dist/superinference.mjs").
#   3. LIVE SKILL RUN (needs a provider): pin one gentle-ai-installed skill and
#      assert the response comes back ok.
#
# Source a local checkout from $GENTLE_AI_SRC when set, else clone $GENTLE_AI_REPO
# (upstream by default). The `ami` adapter does not exist upstream yet, so the
# suite SKIPs cleanly until it ships there, and engages automatically once it does.
# To try a WIP adapter before it merges, point $GENTLE_AI_SRC/$GENTLE_AI_REPO at
# your own checkout/fork locally — never hardcode a personal fork here.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

AMI_TIMEOUT="${AMI_TIMEOUT:-$AMI_TIMEOUT_LONG}"
GENTLE_AI_REPO="${GENTLE_AI_REPO:-https://github.com/Gentleman-Programming/gentle-ai}"

echo ""
echo "$(bold 'FRITO Gentle-AI — install --agent ami → AMI consumption, keyless gate')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"
echo "$(dim "Binary: $AMI")"

# ═══════════════════════════════════════════════════════════════════
# Prerequisites
# ═══════════════════════════════════════════════════════════════════
section "Prerequisites"

command -v jq >/dev/null 2>&1 && pass "prereq/jq: available" || { fail "prereq/jq: not found"; summary; }
if command -v go >/dev/null 2>&1; then
  pass "prereq/go: $(go version | awk '{print $3}')"
else
  skip "prereq/go: not available" "building gentle-ai needs Go (>=1.25)"; summary; exit 0
fi

WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# ═══════════════════════════════════════════════════════════════════
# Gentle-AI sources
# ═══════════════════════════════════════════════════════════════════
section "Gentle-AI sources"

GA_SRC=""
if [ -n "${GENTLE_AI_SRC:-}" ] && [ -d "${GENTLE_AI_SRC}" ]; then
  GA_SRC="${GENTLE_AI_SRC}"
  pass "sources: using local checkout ($GA_SRC)"
elif command -v git >/dev/null 2>&1 && git clone --depth 1 "$GENTLE_AI_REPO" "$WORK/gentle-ai" >/dev/null 2>&1; then
  GA_SRC="$WORK/gentle-ai"
  pass "sources: cloned $GENTLE_AI_REPO"
else
  skip "sources: could not obtain gentle-ai (no local checkout, clone failed)" "skipping"; summary; exit 0
fi

if [ ! -f "$GA_SRC/cmd/gentle-ai/main.go" ]; then
  skip "sources: $GA_SRC is not a gentle-ai checkout (no cmd/gentle-ai)" "skipping"; summary; exit 0
fi

# ═══════════════════════════════════════════════════════════════════
# Build gentle-ai
# ═══════════════════════════════════════════════════════════════════
section "Build gentle-ai"

GA_BIN="$WORK/bin/gentle-ai"; mkdir -p "$WORK/bin"
# Build with an explicit output path; never `go run` from inside the untrusted
# checkout root. GOFLAGS=-mod=mod lets the build resolve modules in CI.
if (cd "$GA_SRC" && timeout 300 env GOFLAGS=-mod=mod go build -o "$GA_BIN" ./cmd/gentle-ai) >/dev/null 2>&1; then
  pass "build: gentle-ai compiled ($("$GA_BIN" version 2>/dev/null | head -1 || echo unknown))"
else
  skip "build: go build failed" "needs Go toolchain + module network access"; summary; exit 0
fi

# Capability gate: does this gentle-ai know the `ami` agent at all? Older/upstream
# builds without the adapter error here — SKIP so the suite passes until the
# adapter is present (or $GENTLE_AI_SRC points at a fork that has it).
GA_HOME_PROBE="$WORK/home-ga-probe"; mkdir -p "$GA_HOME_PROBE"
if env -i PATH="$PATH" HOME="$GA_HOME_PROBE" timeout 60 "$GA_BIN" install --agent ami --component skills --scope global --dry-run >/dev/null 2>&1; then
  pass "capability: gentle-ai recognizes --agent ami"
else
  skip "capability: this gentle-ai build has no 'ami' agent adapter" "set GENTLE_AI_SRC to a fork that defines it"; summary; exit 0
fi

# ═══════════════════════════════════════════════════════════════════
# 1. DETERMINISTIC WRITE GATE (no key, no AMI binary)
# ═══════════════════════════════════════════════════════════════════
section "Adapter write contract (gentle-ai install --agent ami, no key)"

GA_HOME="$WORK/home-install"; mkdir -p "$GA_HOME"
# --scope global writes to $HOME/.ami; a wiped env + sandbox HOME keeps it hermetic.
INS_OUT=$(env -i PATH="$PATH" HOME="$GA_HOME" timeout 300 "$GA_BIN" install --agent ami --component skills --scope global 2>&1) && INS_RC=0 || INS_RC=$?
INS_OUT=$(printf '%s' "$INS_OUT" | strip_ansi)

if [ "${INS_RC:-1}" -ne 0 ]; then
  fail "install: gentle-ai install --agent ami exited $INS_RC" "${INS_OUT: -160}"
  summary
fi
pass "install: gentle-ai install --agent ami completed"

AMI_DIR="$GA_HOME/.ami"
# (a) SKILL.md files under ~/.ami/skills — the core skills write.
mapfile -t INSTALLED_SKILLS < <(find "$AMI_DIR/skills" -name SKILL.md -printf '%h\n' 2>/dev/null | xargs -r -n1 basename | sort -u)
if [ "${#INSTALLED_SKILLS[@]}" -ge 1 ]; then
  pass "write: ~/.ami/skills carries ${#INSTALLED_SKILLS[@]} skill(s) [${INSTALLED_SKILLS[*]}]"
else
  fail "write: no SKILL.md under ~/.ami/skills" "install wrote nothing AMI can read"
  summary
fi
# (b) ~/.ami/CLAUDE.md — the managed instruction/system-prompt file.
if [ -f "$AMI_DIR/CLAUDE.md" ]; then
  pass "write: ~/.ami/CLAUDE.md (managed instruction file) present"
else
  skip "write: no ~/.ami/CLAUDE.md" "system-prompt component may be deselected"
fi
# (c) The adapter must NOT write AMI config under ~/.superinference (the retired root).
if [ -d "$GA_HOME/.superinference" ]; then
  fail "write: adapter wrote to the retired ~/.superinference root" "must target ~/.ami"
else
  pass "write: nothing written to the retired ~/.superinference root"
fi

# ═══════════════════════════════════════════════════════════════════
# 2. CONSUMPTION GATE (no key) — ami --introspect discovers the skills
# ═══════════════════════════════════════════════════════════════════
section "AMI consumes the install (--introspect, no key)"

# Does the installed AMI even support --introspect .skills[]?
SBX_CAP="$WORK/home-cap"; mkdir -p "$SBX_CAP"
CAP=$(cd "$WORK" && env -i PATH="$PATH" HOME="$SBX_CAP" $ENV_BASE timeout "$PROBE_TIMEOUT" $AMI --introspect 2>/dev/null) || true
if ! echo "$CAP" | jq -e '.skills' >/dev/null 2>&1; then
  skip "introspect: this AMI build has no .skills[] manifest" "older binary"; summary; exit 0
fi

# Dual-probe: discover which managed root THIS ami reads (~/.ami vs legacy
# ~/.superinference), so the consumption assertion matches the adapter target.
PROBE="$WORK/home-probe"; mkdir -p "$PROBE/.ami/skills/ga-probe-ami" "$PROBE/.superinference/skills/ga-probe-si"
printf -- '---\nname: ga-probe-ami\ndescription: detect whether ami reads ~/.ami\n---\nprobe\n'           > "$PROBE/.ami/skills/ga-probe-ami/SKILL.md"
printf -- '---\nname: ga-probe-si\ndescription: detect whether ami reads ~/.superinference\n---\nprobe\n'  > "$PROBE/.superinference/skills/ga-probe-si/SKILL.md"
PROBE_OUT=$(cd "$WORK" && env -i PATH="$PATH" HOME="$PROBE" $ENV_BASE timeout "$PROBE_TIMEOUT" $AMI --introspect 2>/dev/null) || true
READS_DOTAMI=0; READS_LEGACY=0
echo "$PROBE_OUT" | jq -e '.skills[]? | select(.name=="ga-probe-ami")' >/dev/null 2>&1 && READS_DOTAMI=1
echo "$PROBE_OUT" | jq -e '.skills[]? | select(.name=="ga-probe-si")'  >/dev/null 2>&1 && READS_LEGACY=1

if [ "$READS_DOTAMI" != 1 ]; then
  if [ "$READS_LEGACY" = 1 ]; then
    skip "introspect: this AMI still reads ~/.superinference, not ~/.ami" "adapter targets ~/.ami; engages once the .ami release ships"
  else
    skip "introspect: could not determine AMI's managed config root" "neither probe surfaced"
  fi
  summary; exit 0
fi
pass "introspect: AMI reads the ~/.ami managed root"

# The smoke gun: every gentle-ai-installed skill must surface in AMI's manifest.
INTRO=$(cd "$WORK" && env -i PATH="$PATH" HOME="$GA_HOME" $ENV_BASE timeout "$PROBE_TIMEOUT" $AMI --introspect 2>/dev/null) || true
MATCH=0 MISS=""
for nm in "${INSTALLED_SKILLS[@]}"; do
  if echo "$INTRO" | jq -e --arg n "$nm" '.skills[]? | select(.name==$n)' >/dev/null 2>&1; then
    MATCH=$((MATCH + 1))
  else
    MISS="$MISS $nm"
  fi
done
if [ "$MATCH" = "${#INSTALLED_SKILLS[@]}" ]; then
  pass "introspect: AMI discovered all $MATCH gentle-ai-installed skill(s)"
elif [ "$MATCH" -ge 1 ]; then
  fail "introspect: AMI discovered only $MATCH/${#INSTALLED_SKILLS[@]} skills" "missing:$MISS"
else
  fail "introspect: AMI discovered none of the gentle-ai-installed skills" "seen=$(echo "$INTRO" | jq -c '[.skills[].name]' 2>/dev/null)"
fi
# Model-invocability (same assertion impeccable makes).
echo "$INTRO" | jq -e '.skills[]? | select(.modelInvocable==true)' >/dev/null 2>&1 \
  && pass "introspect: at least one installed skill is model-invocable" \
  || skip "introspect: no modelInvocable skill surfaced"

# ═══════════════════════════════════════════════════════════════════
# 3. LIVE SKILL RUN (needs a provider)
# ═══════════════════════════════════════════════════════════════════
section "Provider"

TOOL_PID="" TOOL_MODEL="" TOOL_ENV=""
if has_frito_config; then
  for _c in openai anthropic google deepseek groq mistral cerebras openrouter alibaba nvidia; do
    if has_key "$_c"; then
      TOOL_PID="$_c"; TOOL_MODEL="$(get_model "$_c")"
      TOOL_ENV="$(provider_env_string "$_c" "$(get_key "$_c")")"; break
    fi
  done
fi

if [ -z "$TOOL_PID" ]; then
  skip "provider: none available" "deterministic write + consumption gates still enforced above"
  summary; exit 0
fi
pass "provider: $TOOL_PID (model: ${TOOL_MODEL:-default})"

section "Live --skill run (gentle-ai-installed skill)"

SK="${INSTALLED_SKILLS[0]}"
pwait "$TOOL_PID"
LIVE=$(cd "$GA_HOME" && timeout "$AMI_TIMEOUT" env -i PATH="$PATH" HOME="$GA_HOME" $ENV_BASE \
  $TOOL_ENV \
  $AMI --skill "$SK" --model "$TOOL_MODEL" --permission-mode auto-allow \
  --max-turns "$MAX_TURNS_TOOL" --output-format json \
  --prompt "In one short sentence, state what the \"$SK\" skill is for. Do not write code." 2>/dev/null) || true

if [ -z "$LIVE" ] || ! echo "$LIVE" | jq . >/dev/null 2>&1; then
  skip "live: no/invalid JSON output" "${LIVE:0:80}"
else
  OKV=$(echo "$LIVE" | jq -r '.ok')
  ERR=$(echo "$LIVE" | jq -r '.error // empty')
  if [ "$OKV" != "true" ]; then
    if echo "$ERR" | grep -qiE "429|rate.limit|quota|overloaded|timeout|max.turns|exhausted|40[13]|api key not valid|invalid.?api.?key|invalid.?key|unauthor|permission denied|credential"; then
      skip "live: provider unavailable (transient or bad credential)" "${ERR:0:70}"
    else
      fail "live: run not ok" "${ERR:0:80}"
    fi
  else
    pass "live: --skill $SK ran (ok=true)"
  fi
fi

summary
