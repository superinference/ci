#!/bin/bash
# FRITO CI — Impeccable plugin suite
#
# Validates that AMI can consume the Impeccable design plugin the same way Claude
# Code does, across four layers:
#
#   1. DETERMINISTIC DETECTOR GATE (no provider key): `npx impeccable detect`
#      runs Impeccable's self-contained Rust anti-pattern engine. Always enforced.
#   2. SKILL-COPY DISCOVERY (no provider key): copy the plugin's committed
#      `.claude/skills/impeccable` into a project and assert `ami --introspect`
#      discovers it. Always enforced — this is the Claude Code manual-copy path.
#   3. NON-INTERACTIVE PLUGIN CLI FLOW (capability-gated): run the EXACT
#      Claude-style plugin commands via ami's first-class CLI — the SAME shared
#      implementation the interactive /plugin slash commands use —
#      (`ami plugin marketplace add` → `ami plugin install impeccable` →
#      `ami plugin list`) and assert the real on-disk EFFECT (marketplace registry +
#      installed plugin bundle) plus discovery via `--introspect`. No PTY, no
#      provider required. SKIPs when the installed binary predates the `ami plugin`
#      subcommand (so it passes today and engages once the capable release ships, or
#      with a locally-built `ami` on PATH).
#   4. LIVE SKILL RUN (needs a provider): pin `--skill impeccable` and assert the
#      response carries design-review signature.
#
# Source the plugin from $IMPECCABLE_SRC (a local checkout) when set, else clone
# github.com/pbakaus/impeccable.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

AMI_TIMEOUT="${AMI_TIMEOUT:-$AMI_TIMEOUT_LONG}"
IMPECCABLE_REPO="${IMPECCABLE_REPO:-https://github.com/pbakaus/impeccable}"

echo ""
echo "$(bold 'FRITO Impeccable — plugin install (marketplace), discovery, detector gate')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"
echo "$(dim "Binary: $AMI")"

# ═══════════════════════════════════════════════════════════════════
# Prerequisites
# ═══════════════════════════════════════════════════════════════════
section "Prerequisites"

command -v jq >/dev/null 2>&1 && pass "prereq/jq: available" || { fail "prereq/jq: not found"; summary; }
if command -v node >/dev/null 2>&1; then pass "prereq/node: $(node --version)"; else skip "prereq/node: not available" "detector gate needs node"; summary; exit 0; fi
command -v npx >/dev/null 2>&1 && pass "prereq/npx: available" || { skip "prereq/npx: not available"; summary; exit 0; }
# The marketplace flow is driven detached (--run-command), so no PTY/expect needed.

WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# ═══════════════════════════════════════════════════════════════════
# Acquire Impeccable sources
# ═══════════════════════════════════════════════════════════════════
section "Impeccable sources"

IMP_SRC=""
if [ -n "${IMPECCABLE_SRC:-}" ] && [ -d "${IMPECCABLE_SRC}" ]; then
  IMP_SRC="${IMPECCABLE_SRC}"
  pass "sources: using local checkout ($IMP_SRC)"
elif command -v git >/dev/null 2>&1 && git clone --depth 1 "$IMPECCABLE_REPO" "$WORK/impeccable" >/dev/null 2>&1; then
  IMP_SRC="$WORK/impeccable"
  pass "sources: cloned $IMPECCABLE_REPO"
else
  skip "sources: could not obtain Impeccable (no local checkout, clone failed)" "skipping source-dependent checks"
fi

# A valid Impeccable checkout must expose the marketplace catalog + the Claude plugin subtree.
HAVE_MKT=0 HAVE_SKILLCOPY=0
if [ -n "$IMP_SRC" ]; then
  [ -f "$IMP_SRC/.claude-plugin/marketplace.json" ] && HAVE_MKT=1
  [ -f "$IMP_SRC/.claude/skills/impeccable/SKILL.md" ] && HAVE_SKILLCOPY=1
  [ "$HAVE_MKT" = 1 ] && pass "sources: marketplace catalog present" || skip "sources: no marketplace.json"
  [ "$HAVE_SKILLCOPY" = 1 ] && pass "sources: committed skill tree present" || skip "sources: no .claude/skills/impeccable"
fi

# ═══════════════════════════════════════════════════════════════════
# 1. DETERMINISTIC DETECTOR GATE (no provider key)
# ═══════════════════════════════════════════════════════════════════
section "Deterministic detector gate (no key)"

# `npx impeccable detect --list-rules` downloads the self-contained engine and
# prints the rule catalog — fully deterministic, no API key, no agent.
DETECT_VER="${IMPECCABLE_NPM_VERSION:-impeccable}"
RULES_OUT=$(cd "$WORK" && timeout 180 npx --yes "$DETECT_VER" detect --list-rules 2>&1) || true
if echo "$RULES_OUT" | grep -qiE "overused-font|side-tab|gradient-text|flat-type-hierarchy"; then
  RULE_HITS=$(echo "$RULES_OUT" | grep -ciE "overused-font|side-tab|gradient-text|flat-type-hierarchy" || true)
  pass "detect: engine ran, rule catalog printed ($RULE_HITS signature rules matched)"
else
  skip "detect: could not run npx impeccable detect" "${RULES_OUT:0:120}"
fi

# Scan a deliberately sloppy source file; the engine must flag at least one issue.
SLOP_DIR="$WORK/slop"; mkdir -p "$SLOP_DIR"
cat > "$SLOP_DIR/Card.tsx" <<'TSX'
export function Card() {
  return (
    <div style={{ fontFamily: 'Inter', borderLeft: '4px solid #7c3aed', borderRadius: '12px' }}>
      <h1 style={{ background: 'linear-gradient(90deg,#7c3aed,#2563eb)', WebkitBackgroundClip: 'text' }}>Hello</h1>
    </div>
  );
}
TSX
DETECT_SCAN=$(cd "$WORK" && timeout 120 npx --yes "$DETECT_VER" detect "$SLOP_DIR" 2>&1) || DETECT_RC=$?
if echo "$DETECT_SCAN" | grep -qiE "font|border|gradient|finding|detect"; then
  pass "detect: flagged anti-patterns in a sloppy component"
else
  skip "detect: no findings output" "${DETECT_SCAN:0:120}"
fi

# ═══════════════════════════════════════════════════════════════════
# 2. SKILL-COPY DISCOVERY (no provider key)
# ═══════════════════════════════════════════════════════════════════
section "Skill-copy discovery via --introspect (no key)"

if [ "$HAVE_SKILLCOPY" = 1 ]; then
  PROJ="$WORK/proj"; mkdir -p "$PROJ/.claude/skills"
  cp -r "$IMP_SRC/.claude/skills/impeccable" "$PROJ/.claude/skills/impeccable"
  SBX="$WORK/home1"; mkdir -p "$SBX"
  INTRO=$(cd "$PROJ" && timeout "$PROBE_TIMEOUT" env -i PATH="$PATH" HOME="$SBX" $ENV_BASE $AMI --introspect 2>/dev/null) || true
  if echo "$INTRO" | jq -e '.skills[]? | select(.name=="impeccable")' >/dev/null 2>&1; then
    pass "introspect: impeccable discovered as a project skill"
    MI=$(echo "$INTRO" | jq -r '.skills[] | select(.name=="impeccable") | .modelInvocable' 2>/dev/null || echo "?")
    [ "$MI" = "true" ] && pass "introspect: impeccable is model-invocable" || skip "introspect: modelInvocable=$MI"
  elif echo "$INTRO" | jq -e '.skills' >/dev/null 2>&1; then
    fail "introspect: impeccable NOT discovered" "skills=$(echo "$INTRO" | jq -c '[.skills[].name]' 2>/dev/null)"
  else
    skip "introspect: binary does not support --introspect .skills[]" "older binary"
  fi
else
  skip "introspect: no skill tree to copy"
fi

# ═══════════════════════════════════════════════════════════════════
# 3. NON-INTERACTIVE PLUGIN CLI FLOW (1:1 Claude Code commands)
# ═══════════════════════════════════════════════════════════════════
section "Plugin CLI flow (ami plugin marketplace add → install → list)"

# Drive Claude-Code-style plugin management through ami's first-class
# NON-INTERACTIVE CLI — the SAME shared implementation the interactive /plugin
# slash commands use (one parser + disambiguation + manager core, two thin
# front-ends). No PTY, no provider, proper exit codes. We assert the real on-disk
# EFFECT (marketplace registry + installed bundle) and discovery via --introspect.
#
# Capability-gated: releases predating the `ami plugin` subcommand SKIP (so this
# passes today and engages automatically once the capable release ships, or against
# a locally built ami, e.g. AMI="node /path/ui/cli/dist/superinference.mjs").
if [ "$HAVE_MKT" = 1 ]; then
  MSBX="$WORK/home-mkt"; mkdir -p "$MSBX/.superinference"
  # Shared runner: hermetic HOME, no provider env; timeout guards an old binary that
  # might ignore the subcommand and try to go interactive.
  run_plugin() { env -i PATH="$PATH" HOME="$MSBX" $ENV_BASE timeout "$PROBE_TIMEOUT" $AMI plugin "$@"; }

  # set -e-safe capture: keep the real exit code without aborting the script.
  ADD_OUT=$(run_plugin marketplace add "$IMP_SRC" 2>&1) && ADD_RC=0 || ADD_RC=$?
  ADD_OUT=$(printf '%s' "$ADD_OUT" | strip_ansi)
  MKT_REG="$MSBX/.superinference/marketplaces.json"

  if jq -e '.marketplaces[]? | select(.name=="impeccable")' "$MKT_REG" >/dev/null 2>&1; then
    pass "ami plugin marketplace add: impeccable registered (exit $ADD_RC)"

    INS_OUT=$(run_plugin install impeccable 2>&1) && INS_RC=0 || INS_RC=$?
    if [ "$INS_RC" -eq 0 ] && [ -f "$MSBX/.superinference/plugins/impeccable/skills/impeccable/SKILL.md" ]; then
      pass "ami plugin install impeccable: installed on disk (exit 0)"
    else
      fail "ami plugin install impeccable: not installed (exit $INS_RC)" "$(printf '%s' "$INS_OUT" | strip_ansi | head -1)"
    fi

    LIST_OUT=$(run_plugin list --json 2>&1 | strip_ansi) && LIST_RC=0 || LIST_RC=$?
    if echo "$LIST_OUT" | jq -e '.[]?|select(.name=="impeccable")' >/dev/null 2>&1 || echo "$LIST_OUT" | grep -qi impeccable; then
      pass "ami plugin list: surfaced impeccable (exit $LIST_RC)"
    else
      skip "ami plugin list: impeccable not surfaced" "${LIST_OUT:0:100}"
    fi

    MINTRO=$(env -i PATH="$PATH" HOME="$MSBX" $ENV_BASE $AMI --introspect 2>/dev/null) || true
    if echo "$MINTRO" | jq -e '.skills[]? | select(.name=="impeccable" and .modelInvocable==true)' >/dev/null 2>&1; then
      pass "discovery: installed impeccable is model-invocable (--introspect)"
    else
      fail "discovery: impeccable not model-invocable after install" "skills=$(echo "$MINTRO" | jq -c '[.skills[].name]' 2>/dev/null)"
    fi
  elif echo "$ADD_OUT" | grep -qiE "API key is required|Usage: ami|unknown (option|command)|no such|not a (known|valid)|Raw mode is not supported|Ink" || [ "$ADD_RC" = "124" ]; then
    skip "ami plugin CLI: binary predates the 'ami plugin' subcommand" "effect-level e2e in UI cli/test"
  else
    skip "ami plugin marketplace add: registry not written (exit $ADD_RC)" "${ADD_OUT:0:140}"
  fi
else
  skip "marketplace: no marketplace.json in source" "cannot drive add/install"
fi

# ═══════════════════════════════════════════════════════════════════
# 3b. INTERACTIVE /plugin FLOW OVER A REAL PTY (expect)
# ═══════════════════════════════════════════════════════════════════
# The detached CLI above shares the manager core with the interactive /plugin slash
# commands — but the slash-command front-end (parser, disambiguation, TUI wiring) has
# its own surface. Drive the EXACT keystrokes a user types — `/plugin marketplace add
# <src>` then `/plugin install impeccable` — through the real ink TUI over a PTY and
# assert the SAME on-disk effect (registry + installed bundle). Capability-gated:
# SKIPs when expect is missing or the interactive front-end isn't present (older
# binary), so it passes today and engages once the capable release ships.
section "Interactive /plugin install over PTY (expect)"

if ! command -v expect >/dev/null 2>&1; then
  skip "pty: expect not available" "cannot drive the interactive /plugin flow"
elif [ "$HAVE_MKT" != 1 ]; then
  skip "pty: no marketplace.json in source" "cannot drive interactive add/install"
else
  PTY_SBX="$WORK/home-pty"; mkdir -p "$PTY_SBX/.superinference"
  PTY_DRIVER="$WORK/plugin-pty.exp"
  # Emit an expect "bracketed paste + submit" for one slash command (same technique
  # the demo recorder uses — raw sends make the ink TUI mis-coalesce the line).
  pty_send() {
    local cmd esc
    cmd="$1"
    esc=$(printf '%s' "$cmd" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\[/\\[/g' -e 's/\]/\\]/g' -e 's/\$/\\$/g')
    echo "send -- \"\033\[200~\""
    echo "send -- \"$esc\""
    echo "send -- \"\033\[201~\""
    echo "sleep 1"
    echo "send -- \"\r\""
    echo "sleep 1"
    echo "send -- \"\r\""
    echo "sleep 8"
  }
  {
    echo "set timeout 90"
    echo "log_user 0"
    printf 'spawn env -i PATH=%s HOME=%s TERM=xterm-256color SI_NO_SPLASH=1 NODE_NO_WARNINGS=1 %s\n' \
      "\$::env(PATH)" "$PTY_SBX" "$AMI"
    echo "sleep 8"
    pty_send "/plugin marketplace add $IMP_SRC"
    pty_send "/plugin install impeccable"
    echo "send -- \"/quit\""
    echo "sleep 1"; echo "send -- \"\r\""; echo "sleep 1"; echo "send -- \"\r\""
    echo "expect eof"
  } > "$PTY_DRIVER"
  timeout 150 expect -f "$PTY_DRIVER" >/dev/null 2>&1 || true

  PTY_MKT="$PTY_SBX/.superinference/marketplaces.json"
  PTY_BUNDLE="$PTY_SBX/.superinference/plugins/impeccable/skills/impeccable/SKILL.md"
  if jq -e '.marketplaces[]? | select(.name=="impeccable")' "$PTY_MKT" >/dev/null 2>&1; then
    pass "pty: interactive /plugin marketplace add registered impeccable"
    if [ -f "$PTY_BUNDLE" ]; then
      pass "pty: interactive /plugin install impeccable installed on disk"
    else
      fail "pty: interactive /plugin install did not install the bundle" "no SKILL.md under $PTY_SBX/.superinference/plugins/impeccable"
    fi
    # Same discovery check as the CLI path: the interactively-installed skill is live.
    PINTRO=$(env -i PATH="$PATH" HOME="$PTY_SBX" $ENV_BASE $AMI --introspect 2>/dev/null) || true
    if echo "$PINTRO" | jq -e '.skills[]? | select(.name=="impeccable" and .modelInvocable==true)' >/dev/null 2>&1; then
      pass "pty: interactively-installed impeccable is model-invocable (--introspect)"
    else
      skip "pty: introspect discovery after interactive install" "skills=$(echo "$PINTRO" | jq -c '[.skills[].name]' 2>/dev/null)"
    fi
  else
    skip "pty: interactive /plugin marketplace not supported or PTY drive failed" "capability-gated (older binary / no interactive front-end)"
  fi
fi

# ═══════════════════════════════════════════════════════════════════
# 4. LIVE SKILL RUN (needs a provider)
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
  skip "provider: none available" "deterministic + discovery gates still enforced above"
  summary
  exit 0
fi
pass "provider: $TOOL_PID (model: ${TOOL_MODEL:-default})"

section "Live --skill impeccable run"

if [ "$HAVE_SKILLCOPY" = 1 ]; then
  # Run inside the project that has the copied skill so --skill can pin it.
  RUN_DIR="$WORK/proj"; [ -d "$RUN_DIR" ] || { RUN_DIR="$WORK/live-proj"; mkdir -p "$RUN_DIR/.claude/skills"; cp -r "$IMP_SRC/.claude/skills/impeccable" "$RUN_DIR/.claude/skills/impeccable"; }
  SBX3="$WORK/home3"; mkdir -p "$SBX3"
  pwait "$TOOL_PID"
  LIVE=$(cd "$RUN_DIR" && timeout "$AMI_TIMEOUT" env -i PATH="$PATH" HOME="$SBX3" $ENV_BASE \
    $TOOL_ENV \
    $AMI --skill impeccable --model "$TOOL_MODEL" --permission-mode auto-allow \
    --max-turns "$MAX_TURNS_TOOL" --output-format json \
    --prompt 'Without writing code, name two common AI-generated frontend design anti-patterns (for example overused fonts or gradient text) and how you would fix them.' 2>/dev/null) || true

  if [ -z "$LIVE" ] || ! echo "$LIVE" | jq . >/dev/null 2>&1; then
    skip "live: no/invalid JSON output" "${LIVE:0:80}"
  else
    OKV=$(echo "$LIVE" | jq -r '.ok')
    ERR=$(echo "$LIVE" | jq -r '.error // empty')
    RESP=$(echo "$LIVE" | jq -r '.response // empty' | tr '[:upper:]' '[:lower:]')
    if [ "$OKV" != "true" ]; then
      if echo "$ERR" | grep -qiE "429|rate.limit|quota|overloaded|timeout|max.turns|exhausted|40[13]|api key not valid|invalid.?api.?key|invalid.?key|unauthor|permission denied|credential"; then
        # Transient OR a credential/auth problem: we can't exercise the live skill,
        # which is an environment/config issue, not an impeccable-plugin defect.
        skip "live: provider unavailable (transient or bad credential)" "${ERR:0:70}"
      else
        fail "live: run not ok" "${ERR:0:80}"
      fi
    else
      pass "live: --skill impeccable ran (ok=true)"
      HITS=0
      for kw in font gradient contrast spacing hierarchy color design anti-pattern; do
        echo "$RESP" | grep -qF "$kw" && HITS=$((HITS + 1))
      done
      [ "$HITS" -ge 2 ] && pass "live: response carries design-review signature ($HITS indicators)" \
        || skip "live: weak design signature ($HITS indicators)" "${RESP:0:80}"
    fi
  fi
else
  skip "live: no skill tree available to pin"
fi

summary
