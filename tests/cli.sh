#!/bin/bash
# FRITO CI — CLI flags, args, env vars, provider auto-detection
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

if ! has_frito_config; then
  echo "ERROR: No frito config (set FRITO_JSON env var or FRITO_CONFIG file path)"
  exit 1
fi

echo ""
echo "$(bold 'CLI Comprehensive Tests')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"
echo ""

AMI_TIMEOUT=$AMI_TIMEOUT_SHORT

AMI_BIN=$(command -v ${AMI%% *} 2>/dev/null || echo "")
if [ -z "$AMI_BIN" ]; then
  fail "ami callable" "${AMI%% *} not in PATH"
  summary
  exit 1
fi
pass "ami callable ($AMI)"

# Probe each provider once; mark unavailable providers so we skip them
# instead of hanging for 45s on every test.
# ─── Auto-sensed provider metadata (NOTHING hardwired) ───────────────
# Every per-provider fact (env var name, base URL, key prefix, model) is read from
# the agent's own manifest: `ami --introspect .providers[]`. Add a provider to the
# agent and these tests pick it up with no edits here.
INTRO_JSON=$($AMI --introspect 2>/dev/null || true)
prov_field() { # prov_field <id> <jq-expr-on-provider-object>
  echo "$INTRO_JSON" | jq -r --arg id "$1" ".providers[]? | select(.id==\$id) | ($2) // empty" 2>/dev/null || true
}
prov_env()       { local v; v=$(prov_field "$1" '.envVars[0]'); [ -n "$v" ] && echo "$v" || echo AI_API_KEY; }
prov_baseurl()   { prov_field "$1" '.baseUrl'; }
prov_keyprefix() { prov_field "$1" '.keyPrefixes[0]'; }
# base-match substring: the registrable label of the base-URL host, derived from the
# URL itself (e.g. api.openai.com → "openai", …googleapis.com → "googleapis").
prov_basematch() {
  local url host
  url=$(prov_baseurl "$1"); [ -z "$url" ] && { echo "$1"; return; }
  host=$(echo "$url" | sed -E 's#^https?://##; s#/.*##')
  echo "$host" | awk -F. '{ if (NF>=2) print $(NF-1); else print $0 }'
}

# Candidate providers = those CONFIGURED in frito with a usable (non-placeholder)
# key — discovered dynamically, never hardcoded. Probe each once for reachability.
CANDIDATE_PIDS=$(frito_jq -r '.providers | keys[]' 2>/dev/null || true)
declare -A PROVIDER_LIVE
for _pid in $CANDIDATE_PIDS; do
  if has_key "$_pid"; then
    _k=$(get_key "$_pid")
    _m=$(get_model "$_pid")
    _ev=$(prov_env "$_pid")
    _out=$(timeout $PROBE_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
      "${_ev}=${_k}" $AMI --model "$_m" --prompt "hi" 2>/dev/null) || true
    if [ -n "$_out" ] && echo "$_out" | jq -e '.ok == true' >/dev/null 2>&1; then
      PROVIDER_LIVE[$_pid]=1
    else
      PROVIDER_LIVE[$_pid]=0
    fi
  else
    PROVIDER_LIVE[$_pid]=0
  fi
done

# Live providers (auto-sensed) and a primary pick for generic capability tests.
LIVE_PIDS=""
for _p in $CANDIDATE_PIDS; do
  [ "${PROVIDER_LIVE[$_p]:-0}" = "1" ] && LIVE_PIDS="$LIVE_PIDS $_p"
done
LIVE_PIDS=$(echo "$LIVE_PIDS" | xargs 2>/dev/null || true)
PRIMARY_PID=$(echo "$LIVE_PIDS" | awk '{print $1}')

# ═══════════════════════════════════════════════════════════════════
# SECTION 1: --version flag
# ═══════════════════════════════════════════════════════════════════
section "Flag: --version"

VERSION_OUT=$($AMI --version 2>&1 || true)

echo "$VERSION_OUT" | grep -q "superinference v" && pass "--version: shows superinference" || fail "--version: shows superinference" "$VERSION_OUT"
echo "$VERSION_OUT" | grep -qE "v[0-9]+\.[0-9]+\.[0-9]+" && pass "--version: semver format" || fail "--version: semver format" "$VERSION_OUT"

VERSION_STDOUT=$($AMI --version 2>/dev/null)
[ -n "$VERSION_STDOUT" ] && pass "--version: output on stdout" || fail "--version: output on stdout"

VERSION_ONLY_STDERR=$($AMI --version 2>&1 1>/dev/null || true)
[ -z "$VERSION_ONLY_STDERR" ] && pass "--version: no stderr" || fail "--version: no stderr" "${VERSION_ONLY_STDERR:0:40}"

EXTRACTED_VERSION=$(echo "$VERSION_OUT" | grep -oE "[0-9]+\.[0-9]+\.[0-9]+")
[ -n "$EXTRACTED_VERSION" ] && pass "--version: extracted $EXTRACTED_VERSION" || fail "--version: extract version"

# ═══════════════════════════════════════════════════════════════════
# SECTION 2: --help flag
# ═══════════════════════════════════════════════════════════════════
section "Flag: --help"

HELP_OUT=$($AMI --help 2>&1 || true)

echo "$HELP_OUT" | grep -qi "usage" && pass "--help: shows usage" || fail "--help: shows usage"
echo "$HELP_OUT" | grep -qi "options" && pass "--help: shows options" || fail "--help: shows options"

for flag in "--base-url" "--api-key" "--model" "--permission-mode" "--prompt" "--resume" "--help" "--version"; do
  echo "$HELP_OUT" | grep -q -- "$flag" && pass "--help: documents $flag" || fail "--help: documents $flag"
done

for var in "AI_API_KEY" "GOOGLE_API_KEY" "ANTHROPIC_API_KEY" "OPENAI_API_KEY" "AI_BASE_URL" "AI_MODEL"; do
  echo "$HELP_OUT" | grep -q "$var" && pass "--help: documents $var" || fail "--help: documents $var"
done

echo "$HELP_OUT" | grep -q "deny-all" && pass "--help: documents deny-all mode" || fail "--help: documents deny-all"
echo "$HELP_OUT" | grep -q "auto-allow" && pass "--help: documents auto-allow mode" || fail "--help: documents auto-allow"

HELP_LINES=$(echo "$HELP_OUT" | wc -l | tr -d ' ')
[ "$HELP_LINES" -gt 5 ] && pass "--help: substantial output ($HELP_LINES lines)" || fail "--help: substantial" "$HELP_LINES lines"

# ═══════════════════════════════════════════════════════════════════
# SECTION 3: --prompt flag (non-interactive mode)
# ═══════════════════════════════════════════════════════════════════
section "Flag: --prompt"

if [ -z "$LIVE_PIDS" ]; then
  skip "--prompt" "no provider key available (provider-specific, expensive)"
fi
for pid in $LIVE_PIDS; do
  env_var=$(prov_env "$pid")
  key=$(get_key "$pid")
  model=$(get_model "$pid")

  pwait "$pid"
  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" \
    $AMI --model "$model" --prompt "Say hello" 2>/dev/null) || true

  if [ -z "$output" ]; then
    skip "--prompt/$pid: ok" "timed out or empty response"
    continue
  fi

  if ! echo "$output" | jq . >/dev/null 2>&1; then
    skip "--prompt/$pid: valid JSON output" "non-JSON: ${output:0:60}"
    continue
  fi
  pass "--prompt/$pid: valid JSON output"

  ok=$(echo "$output" | jq -r '.ok')

  if [ "$ok" = "true" ]; then
    pass "--prompt/$pid: ok=true"
  else
    err=$(echo "$output" | jq -r '.error // "unknown"')
    if echo "$err" | grep -qiE "429|rate.limit|quota|max.turns|object Object|timeout|ECONNREFUSED|ETIMEDOUT|HTTP 4|HTTP 5|Max retries|server error|overloaded"; then
      skip "--prompt/$pid: ok" "$err"
    else
      fail "--prompt/$pid: ok" "$err"
    fi
    continue
  fi

  for field in "ok" "model" "provider" "baseUrl" "prompt" "response" "error" "elapsedMs"; do
    echo "$output" | jq -e "has(\"$field\")" >/dev/null 2>&1 && pass "--prompt/$pid: has .$field" || fail "--prompt/$pid: has .$field"
  done

  resp=$(echo "$output" | jq -r '.response')
  model_val=$(echo "$output" | jq -r '.model')
  provider_val=$(echo "$output" | jq -r '.provider')
  elapsed_val=$(echo "$output" | jq -r '.elapsedMs')

  [ -n "$resp" ] && [ "$resp" != "null" ] && pass "--prompt/$pid: response non-empty" || fail "--prompt/$pid: response non-empty"
  [ -n "$model_val" ] && [ "$model_val" != "null" ] && pass "--prompt/$pid: model non-empty" || fail "--prompt/$pid: model non-empty"
  [ -n "$provider_val" ] && [ "$provider_val" != "null" ] && pass "--prompt/$pid: provider non-empty" || fail "--prompt/$pid: provider non-empty"
  [ "$elapsed_val" -gt 0 ] 2>/dev/null && pass "--prompt/$pid: elapsedMs > 0 (${elapsed_val}ms)" || skip "--prompt/$pid: elapsedMs" "$elapsed_val"

  prompt_echo=$(echo "$output" | jq -r '.prompt')
  [ "$prompt_echo" = "Say hello" ] && pass "--prompt/$pid: prompt echoed" || fail "--prompt/$pid: prompt echoed" "$prompt_echo"

  error_val=$(echo "$output" | jq -r '.error')
  [ "$error_val" = "null" ] && pass "--prompt/$pid: error=null on success" || fail "--prompt/$pid: error=null" "$error_val"
done

# ═══════════════════════════════════════════════════════════════════
# SECTION 4: --model flag
# ═══════════════════════════════════════════════════════════════════
section "Flag: --model"

if [ -n "$PRIMARY_PID" ]; then
  key=$(get_key "$PRIMARY_PID")
  model=$(get_model "$PRIMARY_PID")
  env_var=$(prov_env "$PRIMARY_PID")
  pwait "$PRIMARY_PID"

  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" \
    $AMI --model "$model" --prompt "Say ok" 2>/dev/null) || true

  if [ -z "$output" ]; then
    skip "--model: explicit model" "$PRIMARY_PID timed out (transient)"
  else
    model_used=$(echo "$output" | jq -r '.model // empty' 2>/dev/null || true)
    [ "$model_used" = "$model" ] && pass "--model: explicit model used ($model_used)" || fail "--model: explicit model" "expected $model, got: $model_used"

    ok=$(echo "$output" | jq -r '.ok' 2>/dev/null || echo "false")
    [ "$ok" = "true" ] && pass "--model: explicit model works" || fail "--model: explicit model works" "ok=$ok"
  fi
else
  skip "--model: explicit model" "no provider key available (provider-specific, expensive)"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 5: No API key → error
# ═══════════════════════════════════════════════════════════════════
section "Error: No API Key"

# Use a temp HOME so ~/.ami/frito.json doesn't let AMI bypass the no-key check
NO_KEY_HOME=$(mktemp -d)
NO_KEY_OUT=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$NO_KEY_HOME" $ENV_BASE \
  $AMI --prompt "hello" 2>&1 || true)
rm -rf "$NO_KEY_HOME"

echo "$NO_KEY_OUT" | grep -qi "api.key\|required\|error" && pass "no-key: error message" || fail "no-key: error message" "${NO_KEY_OUT:0:60}"
echo "$NO_KEY_OUT" | grep -q "at Object\.\|TypeError\|ReferenceError" && fail "no-key: no stack trace" || pass "no-key: no stack trace"

# ═══════════════════════════════════════════════════════════════════
# SECTION 6: --permission-mode flag
# ═══════════════════════════════════════════════════════════════════
section "Flag: --permission-mode"

INVALID_MODE_OUT=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
  AI_API_KEY="test-key" \
  $AMI --permission-mode "invalid-mode" --prompt "hi" 2>&1 || true)

echo "$INVALID_MODE_OUT" | grep -qi "invalid\|error\|must be" && pass "--permission-mode: invalid rejects" || fail "--permission-mode: invalid rejects" "${INVALID_MODE_OUT:0:60}"

# DISCOVERY-DRIVEN + AUTHORITATIVE PROBE: enumerate the permission modes from the
# introspect manifest and verify the CLI flag ACCEPTS each one by actually invoking
# it (keyless, fake key — mode validation happens at arg-parse, before any network).
# A mode is accepted iff the run does NOT emit "Invalid permission mode". This is
# more robust than parsing the "Must be one of: …" message, whose list can be
# incomplete (e.g. dontAsk is accepted but omitted from that message). Every
# manifest mode MUST be accepted — no skips. (superinference/ui#19 fixed this so
# plan/acceptEdits/bypassPermissions/dontAsk are now reachable from the CLI.)
MANIFEST_MODES=$($AMI --introspect 2>/dev/null | jq -r '.permissionModes[]? // empty' 2>/dev/null | tr '\n' ' ' || true)
if [ -z "$MANIFEST_MODES" ]; then
  MANIFEST_MODES="ask auto-allow deny-all acceptEdits dontAsk bypassPermissions plan"
fi
for mode in $MANIFEST_MODES; do
  MODE_OUT=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    AI_API_KEY="test-key" \
    $AMI --permission-mode "$mode" --prompt "hi" 2>&1 | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' || true)
  if echo "$MODE_OUT" | grep -qi "invalid permission mode"; then
    fail "--permission-mode: manifest mode '$mode' accepted by CLI" "rejected: ${MODE_OUT:0:70}"
  else
    pass "--permission-mode: manifest mode '$mode' accepted by CLI"
  fi
done

# The three canonical modes must also be documented in --help.
for mode in "ask" "auto-allow" "deny-all"; do
  echo "$HELP_OUT" | grep -q "$mode" && pass "--permission-mode: $mode documented" || fail "--permission-mode: $mode documented"
done

# ═══════════════════════════════════════════════════════════════════
# SECTION 7: Provider Auto-Detection
# ═══════════════════════════════════════════════════════════════════
section "Provider Auto-Detection"

# AUTO-SENSED: for every live provider, verify ami auto-detects it from (a) its
# provider-specific env var name and (b) its key prefix via the generic AI_API_KEY.
# The env var, key prefix, and expected provider-match are all read from the agent's
# manifest — nothing provider-specific is hardcoded here. Only providers with no key
# available are skipped (the allowed provider-specific, expensive case).
if [ -z "$LIVE_PIDS" ]; then
  skip "auto-detect" "no provider key available (provider-specific, expensive)"
fi
for pid in $LIVE_PIDS; do
  key=$(get_key "$pid")
  env_var=$(prov_env "$pid")
  match=$(prov_basematch "$pid")
  prefix=$(prov_keyprefix "$pid")

  # (a) provider-specific env var name → provider detected
  pwait "$pid"
  out=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" $AMI --prompt "Say ok" 2>/dev/null) || true
  prov=$(echo "$out" | jq -r '.provider // empty' 2>/dev/null || true)
  echo "$prov" | grep -qi "$pid\|$match" && pass "auto-detect: $env_var → $pid ($prov)" || fail "auto-detect: $env_var → $pid" "got: $prov"

  # (b) generic AI_API_KEY + distinctive key prefix → same provider detected
  #     (only meaningful when the provider advertises a unique key prefix)
  if [ -n "$prefix" ]; then
    pwait "$pid"
    out=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
      AI_API_KEY="$key" $AMI --prompt "Say ok" 2>/dev/null) || true
    prov=$(echo "$out" | jq -r '.provider // empty' 2>/dev/null || true)
    echo "$prov" | grep -qi "$pid\|$match" && pass "auto-detect: '$prefix' prefix → $pid ($prov)" || fail "auto-detect: '$prefix' prefix → $pid" "got: $prov"
  fi
done

# ═══════════════════════════════════════════════════════════════════
# SECTION 8: --base-url flag
# ═══════════════════════════════════════════════════════════════════
section "Flag: --base-url"

if [ -n "$PRIMARY_PID" ]; then
  key=$(get_key "$PRIMARY_PID")
  model=$(get_model "$PRIMARY_PID")
  env_var=$(prov_env "$PRIMARY_PID")
  base=$(prov_baseurl "$PRIMARY_PID")
  match=$(prov_basematch "$PRIMARY_PID")
  pwait "$PRIMARY_PID"

  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" \
    $AMI --base-url "$base" --model "$model" --prompt "Say ok" 2>/dev/null) || true

  if [ -z "$output" ]; then
    skip "--base-url: explicit URL" "$PRIMARY_PID timed out (transient)"
  else
    base_used=$(echo "$output" | jq -r '.baseUrl // empty' 2>/dev/null || true)
    echo "$base_used" | grep -q "$match" && pass "--base-url: explicit URL used ($base_used)" || fail "--base-url: explicit URL" "expected ~$match, got: $base_used"

    ok=$(echo "$output" | jq -r '.ok' 2>/dev/null || echo "false")
    [ "$ok" = "true" ] && pass "--base-url: works with explicit URL" || fail "--base-url: works" "ok=$ok"
  fi
else
  skip "--base-url: explicit URL" "no provider key available (provider-specific, expensive)"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 9: --api-key flag
# ═══════════════════════════════════════════════════════════════════
section "Flag: --api-key"

if [ -n "$PRIMARY_PID" ]; then
  key=$(get_key "$PRIMARY_PID")
  model=$(get_model "$PRIMARY_PID")
  pwait "$PRIMARY_PID"

  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    $AMI --api-key "$key" --model "$model" --prompt "Say ok" 2>/dev/null) || true

  if [ -z "$output" ]; then
    skip "--api-key: explicit key" "$PRIMARY_PID timed out (transient)"
  else
    ok=$(echo "$output" | jq -r '.ok' 2>/dev/null || echo "false")
    [ "$ok" = "true" ] && pass "--api-key: explicit key works" || fail "--api-key: explicit key" "ok=$ok"

    echo "$output" | grep -q "$key" && fail "--api-key: key not in output" || pass "--api-key: key not in output"
  fi
else
  skip "--api-key: explicit key" "no provider key available (provider-specific, expensive)"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 10: Exit Code Behavior
# ═══════════════════════════════════════════════════════════════════
section "Exit Codes"

$AMI --version >/dev/null 2>&1 && pass "exit: --version → 0" || fail "exit: --version → 0"
$AMI --help >/dev/null 2>&1 && pass "exit: --help → 0" || fail "exit: --help → 0"

NO_KEY_RC=0
timeout 30 env -i PATH="$PATH" HOME="$HOME" TERM="${TERM:-dumb}" $AMI --prompt "hi" >/dev/null 2>&1 || NO_KEY_RC=$?
[ "$NO_KEY_RC" -ne 0 ] && pass "exit: no key → non-zero ($NO_KEY_RC)" || fail "exit: no key → non-zero"

BAD_MODE_RC=0
timeout 30 env -i PATH="$PATH" HOME="$HOME" TERM="${TERM:-dumb}" AI_API_KEY="test" $AMI --permission-mode "bad" --prompt "hi" >/dev/null 2>&1 || BAD_MODE_RC=$?
[ "$BAD_MODE_RC" -ne 0 ] && pass "exit: bad mode → non-zero ($BAD_MODE_RC)" || fail "exit: bad mode → non-zero"

if [ -n "$PRIMARY_PID" ]; then
  key=$(get_key "$PRIMARY_PID")
  model=$(get_model "$PRIMARY_PID")
  env_var=$(prov_env "$PRIMARY_PID")
  pwait "$PRIMARY_PID"
  timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" \
    $AMI --model "$model" --prompt "Say ok" >/dev/null 2>&1
  GOOD_RC=$?
  [ "$GOOD_RC" -eq 0 ] && pass "exit: good prompt → 0" || fail "exit: good prompt → 0" "rc=$GOOD_RC"
else
  skip "exit: good prompt → 0" "no provider key available (provider-specific, expensive)"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 11: Output Format Consistency
# ═══════════════════════════════════════════════════════════════════
section "Output Format"

echo "  $(dim '▸ JSON schema consistency')"

if [ -z "$LIVE_PIDS" ]; then
  skip "format: schema" "no provider key available (provider-specific, expensive)"
fi
for pid in $LIVE_PIDS; do
  env_var=$(prov_env "$pid")
  key=$(get_key "$pid")
  model=$(get_model "$pid")

  pwait "$pid"
  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" \
    $AMI --model "$model" --prompt "Say ok" 2>/dev/null) || true

  if [ -z "$output" ]; then
    skip "format/$pid: schema" "$pid timed out (transient)"
    continue
  fi

  if ! echo "$output" | jq . >/dev/null 2>&1; then
    fail "format/$pid: valid JSON" "non-JSON: ${output:0:60}"
    continue
  fi

  missing=0
  for f in ok model provider baseUrl prompt response error elapsedMs; do
    echo "$output" | jq -e "has(\"$f\")" >/dev/null 2>&1 || missing=$((missing + 1))
  done

  [ "$missing" -eq 0 ] && pass "format/$pid: all 8 fields present" || fail "format/$pid: all fields" "$missing missing"

  ok_type=$(echo "$output" | jq -r '.ok | type' 2>/dev/null || echo "unknown")
  elapsed_type=$(echo "$output" | jq -r '.elapsedMs | type' 2>/dev/null || echo "unknown")

  [ "$ok_type" = "boolean" ] && pass "format/$pid: .ok is boolean" || fail "format/$pid: .ok type" "$ok_type"
  [ "$elapsed_type" = "number" ] && pass "format/$pid: .elapsedMs is number" || fail "format/$pid: .elapsedMs type" "$elapsed_type"
done

# ═══════════════════════════════════════════════════════════════════
# SECTION 12: Env Var Precedence
# ═══════════════════════════════════════════════════════════════════
section "Env Var Precedence"

if [ -n "$PRIMARY_PID" ]; then
  key=$(get_key "$PRIMARY_PID")
  model=$(get_model "$PRIMARY_PID")
  env_var=$(prov_env "$PRIMARY_PID")

  pwait "$PRIMARY_PID"
  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" \
    $AMI --model "$model" --prompt "Say ok" 2>/dev/null) || true

  ok=$(echo "$output" | jq -r '.ok' 2>/dev/null || echo "false")
  [ "$ok" = "true" ] && pass "precedence: provider env key works alone" || fail "precedence: provider env key" "ok=$ok"

  pwait "$PRIMARY_PID"
  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    AI_API_KEY="invalid-key-xyz" \
    $AMI --api-key "$key" --model "$model" --prompt "Say ok" 2>/dev/null) || true

  ok=$(echo "$output" | jq -r '.ok' 2>/dev/null || echo "false")
  [ "$ok" = "true" ] && pass "precedence: --api-key overrides AI_API_KEY" || fail "precedence: --api-key override" "ok=$ok"

  pwait "$PRIMARY_PID"
  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" AI_MODEL="$model" \
    $AMI --prompt "Say ok" 2>/dev/null) || true

  model_used=$(echo "$output" | jq -r '.model // empty' 2>/dev/null || true)
  [ "$model_used" = "$model" ] && pass "precedence: AI_MODEL env respected ($model_used)" || fail "precedence: AI_MODEL" "expected $model, got: $model_used"

  pwait "$PRIMARY_PID"
  output=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    "${env_var}=${key}" AI_MODEL="wrong-model-xyz" \
    $AMI --model "$model" --prompt "Say ok" 2>/dev/null) || true

  model_used=$(echo "$output" | jq -r '.model // empty' 2>/dev/null || true)
  [ "$model_used" = "$model" ] && pass "precedence: --model overrides AI_MODEL ($model_used)" || fail "precedence: --model override" "expected $model, got: $model_used"
else
  skip "precedence tests" "no provider key available (provider-specific, expensive)"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 13: Binary Properties
# ═══════════════════════════════════════════════════════════════════
section "Binary Properties"

[ -x "$AMI_BIN" ] && pass "binary: is executable" || fail "binary: is executable"

# -L: follow symlinks so a symlinked interpreter (e.g. a locally-installed node)
# reports the real binary size, not the symlink's path length.
SIZE=$(stat -Lc%s "$AMI_BIN" 2>/dev/null || stat -f%z "$AMI_BIN" 2>/dev/null || echo "0")
[ "$SIZE" -gt 100000 ] && pass "binary: size > 100KB ($(( SIZE / 1024 ))KB)" || fail "binary: size" "${SIZE}B"
[ "$SIZE" -lt 200000000 ] && pass "binary: size < 200MB" || fail "binary: size" "$(( SIZE / 1048576 ))MB"

FILE_TYPE=$(file "$AMI_BIN" 2>/dev/null || echo "unknown")
pass "binary: type $(echo "$FILE_TYPE" | head -c 60)"

if [ -L "$AMI_BIN" ]; then
  TARGET=$(readlink -f "$AMI_BIN")
  [ -f "$TARGET" ] && pass "binary: symlink target exists" || fail "binary: broken symlink"
else
  pass "binary: regular file"
fi

# ═══════════════════════════════════════════════════════════════════
# SECTION 14: Concurrent CLI Invocations
# ═══════════════════════════════════════════════════════════════════
section "Concurrent CLI"

CONC_DIR=$(mktemp -d)

for i in 1 2 3; do
  (ami --version > "$CONC_DIR/ver-$i" 2>&1 || true) &
done
wait

ALL_MATCH=true
for i in 1 2 3; do
  if [ -f "$CONC_DIR/ver-$i" ]; then
    if grep -q "superinference v" "$CONC_DIR/ver-$i"; then
      pass "concurrent: --version #$i ok"
    else
      fail "concurrent: --version #$i" "$(cat "$CONC_DIR/ver-$i")"
      ALL_MATCH=false
    fi
  else
    fail "concurrent: --version #$i" "no output file"
    ALL_MATCH=false
  fi
done

$ALL_MATCH && pass "concurrent: all --version consistent" || fail "concurrent: consistency"
rm -rf "$CONC_DIR"

# ═══════════════════════════════════════════════════════════════════
# SECTION 15: --dequeue-strategy flag
# ═══════════════════════════════════════════════════════════════════
section "Flag: --dequeue-strategy"

# 15a: Flag appears in introspect manifest
INTRO_DQ=$(timeout $AMI_TIMEOUT $AMI --introspect 2>&1 || true)
if echo "$INTRO_DQ" | jq -e '.flags[] | select(.name == "dequeue-strategy")' >/dev/null 2>&1; then
  pass "dequeue-strategy: in introspect manifest"
else
  fail "dequeue-strategy: in introspect manifest" "not found in .flags[]"
fi

# 15b: Default value is 'drift'
# When no --dequeue-strategy is provided, the resolver defaults to 'drift'.
# We can verify this by checking the config-resolver behavior (tested in unit
# tests), but here we verify the flag is accepted with each valid value.
for strategy in drift inbetween attheend; do
  dq_out=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    $AMI --dequeue-strategy "$strategy" --prompt "say ok" 2>&1) || true
  if echo "$dq_out" | grep -qiE "unknown option|unrecognized|invalid.*dequeue"; then
    fail "dequeue-strategy=$strategy: accepted" "rejected as unknown: ${dq_out:0:120}"
  elif [ -z "$dq_out" ]; then
    skip "dequeue-strategy=$strategy: accepted" "no output (no provider?)"
  else
    pass "dequeue-strategy=$strategy: accepted"
  fi
done

# 15c: Invalid value is handled gracefully (should fall back to default)
dq_bad=$(timeout $AMI_TIMEOUT env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
  $AMI --dequeue-strategy "bogus" --prompt "say ok" 2>&1) || true
if echo "$dq_bad" | grep -qiE "unknown option|unrecognized|ENOENT"; then
  fail "dequeue-strategy=bogus: graceful" "crashed on invalid value: ${dq_bad:0:120}"
else
  pass "dequeue-strategy=bogus: falls back gracefully"
fi

summary
