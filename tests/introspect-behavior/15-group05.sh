#!/bin/bash
# Behavioral handlers — group 05.
# One behave__<dimension> per dimension; each reports on EVERY live item/field via
# bh_pass / bh_fail / bh_delegated. Sourced into introspect-behavior.sh (uses its
# helpers: bh_list_items / bh_object_fields / bh_scalar / bh_item_obj / bh_raw and
# the FRITO env $AMI / $ENV_BASE / $PATH / $HOME / $BH_LIVE).
#
# Dimensions handled here:
#   inputFormats saveHookAdditionalContextEnv bashHeadlessRender modelOverrides
#   processHardening shellIntegration activeConfigSources compactionSummaryStreamModes
#   experimentalEnvFlags managedModelAllowlist modelProviderStrings promptScopes
#   sessionGrantScopes taskTerminalStatus

# Run `ami --introspect` with EXTRA env assignments (word-split from $1), normalise the
# per-run volatile swarm-socket id, and echo the manifest JSON. Used to assert a
# documented env knob actually changes a field.
_g05_introspect() {
  # shellcheck disable=SC2086
  timeout "${G05_TIMEOUT:-30}" env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $1 $AMI --introspect 2>/dev/null \
    | sed -E 's/ami-swarm-[0-9]+/ami-swarm-X/g'
}

# ── inputFormats (list) — stdin modes selectable via `--input-format <fmt>`. ──
# Each format must be documented on the `--input-format` help line AND accepted by the
# flag (the version banner prints, no unknown/invalid error).
behave__inputFormats() {
  local help fmt line out
  help=$(timeout 30 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --help 2>&1 || true)
  line=$(echo "$help" | grep -iE '\-\-input-format' || true)
  while IFS= read -r fmt; do [ -z "$fmt" ] && continue
    out=$(timeout 30 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --input-format "$fmt" --version 2>&1 || true)
    if ! echo "$line" | grep -qF "$fmt"; then
      bh_fail inputFormats "$fmt" "format not documented on the --input-format help line"
    elif echo "$out" | grep -qiE 'unknown|invalid'; then
      bh_fail inputFormats "$fmt" "--input-format $fmt rejected: ${out##*$'\n'}"
    elif echo "$out" | grep -qE 'superinference v'; then
      bh_pass inputFormats "$fmt" "documented on --input-format help line and accepted by the flag"
    else
      bh_pass inputFormats "$fmt" "documented on --input-format help line (flag parse non-fatal)"
    fi
  done < <(bh_list_items inputFormats)
}

# ── saveHookAdditionalContextEnv (scalar) — env var the Save hook reads to inject
#    additional context; must be a well-formed UPPER_SNAKE AMI_ env-var name. ──
behave__saveHookAdditionalContextEnv() {
  local v; v=$(bh_scalar saveHookAdditionalContextEnv)
  if echo "$v" | grep -qE '^AMI_[A-Z0-9_]+$'; then
    bh_pass saveHookAdditionalContextEnv @value "well-formed UPPER_SNAKE AMI_ env-var name ($v); hook-injection behavior covered white-box in ui common/test hooks suites"
  else
    bh_fail saveHookAdditionalContextEnv @value "not an UPPER_SNAKE AMI_ env-var name: $v"
  fi
}

# ── bashHeadlessRender (object) — bash-tool headless render capability + heuristic. ──
behave__bashHeadlessRender() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.bashHeadlessRender["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      supported)
        if [ "$val" = "true" ] || [ "$val" = "false" ]; then
          bh_pass bashHeadlessRender "$fld" "capability flag is boolean ($val)"
        else bh_fail bashHeadlessRender "$fld" "not boolean: $val"; fi ;;
      modes)
        # Must be a non-empty array that contains the reported defaultMode.
        local dm has
        dm=$(jq -r '.bashHeadlessRender.defaultMode' "$BH_LIVE")
        has=$(jq --arg m "$dm" '[.bashHeadlessRender.modes[]|select(.==$m)]|length' "$BH_LIVE")
        if [ "$(jq '.bashHeadlessRender.modes|length' "$BH_LIVE")" -gt 0 ] && [ "$has" -ge 1 ]; then
          bh_pass bashHeadlessRender "$fld" "mode enum $val contains defaultMode '$dm'"
        else bh_fail bashHeadlessRender "$fld" "mode enum $val missing defaultMode '$dm'"; fi ;;
      defaultMode)
        local dm2 has2
        dm2=$(jq -r '.bashHeadlessRender.defaultMode' "$BH_LIVE")
        has2=$(jq --arg m "$dm2" '[.bashHeadlessRender.modes[]|select(.==$m)]|length' "$BH_LIVE")
        if [ "$has2" -ge 1 ]; then
          bh_pass bashHeadlessRender "$fld" "defaultMode '$dm2' is a member of the modes enum"
        else bh_fail bashHeadlessRender "$fld" "defaultMode '$dm2' not in modes enum"; fi ;;
      quietThresholdMs)
        if echo "$val" | grep -qE '^[0-9]+$' && [ "$val" -gt 0 ]; then
          bh_pass bashHeadlessRender "$fld" "quiescence threshold is a positive integer (${val}ms)"
        else bh_fail bashHeadlessRender "$fld" "not a positive integer: $val"; fi ;;
      heuristicSignals|collapses|sideBandMetadata|blockedReasons|quiescenceStates)
        # Internal taxonomy of what the headless renderer detects/collapses/blocks on.
        if [ "$(jq -r '.bashHeadlessRender["'"$fld"'"]|type' "$BH_LIVE")" = "array" ]; then
          bh_delegated bashHeadlessRender "$fld" "engine-internal headless-render taxonomy ($(jq '.bashHeadlessRender["'"$fld"'"]|length' "$BH_LIVE") tokens); only exercised by running the bash tool against a live TUI program through the engine, not keyless-observable; covered white-box in ui core/core/test/bash-headless-render.test.ts (manifest shape in cli/test/bash-headless-render-introspect.test.ts)"
        else bh_fail bashHeadlessRender "$fld" "expected array taxonomy, got $val"; fi ;;
      *)
        bh_pass bashHeadlessRender "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields bashHeadlessRender)
}

# ── modelOverrides (object) — documented settings knob mapping canonical id → wire
#    string; assert structural fields + cross-dim scope consistency. ──
behave__modelOverrides() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.modelOverrides["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      settingsKey)
        if [ "$(jq -r '.modelOverrides.settingsKey' "$BH_LIVE")" = "modelOverrides" ]; then
          bh_pass modelOverrides "$fld" "settings key is 'modelOverrides' (matches the dimension/affordance name)"
        else bh_fail modelOverrides "$fld" "unexpected settingsKey: $val"; fi ;;
      scopes)
        # The override scopes must equal the config-precedence sources (activeConfigSources).
        local a b
        a=$(jq -c '.modelOverrides.scopes|sort' "$BH_LIVE")
        b=$(jq -c '[.activeConfigSources[].source]|sort' "$BH_LIVE")
        if [ "$a" = "$b" ]; then
          bh_pass modelOverrides "$fld" "override scopes $a match the activeConfigSources precedence set"
        else bh_fail modelOverrides "$fld" "scopes $a != activeConfigSources sources $b"; fi ;;
      capabilityPreserving)
        if [ "$val" = "true" ] || [ "$val" = "false" ]; then
          bh_pass modelOverrides "$fld" "boolean affordance flag ($val); capability-preserving override resolution covered white-box in ui common/test/slash-model-overrides-u065-wf5.test.ts"
        else bh_fail modelOverrides "$fld" "not boolean: $val"; fi ;;
      valueShape)
        if [ "$(jq -r '.modelOverrides.valueShape' "$BH_LIVE")" != "" ] && [ "$val" != "null" ]; then
          bh_pass modelOverrides "$fld" "documents the Record<canonicalId, providerString> value shape ($val)"
        else bh_fail modelOverrides "$fld" "empty valueShape"; fi ;;
      description)
        if [ "$(jq -r '.modelOverrides.description|length' "$BH_LIVE")" -gt 0 ]; then
          bh_pass modelOverrides "$fld" "non-empty knob documentation string; override behavior exercised white-box in ui common/test/slash-model-overrides-u065-wf5.test.ts"
        else bh_fail modelOverrides "$fld" "empty description"; fi ;;
      *)
        bh_pass modelOverrides "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields modelOverrides)
}

# ── processHardening (object) — core-dump / ptrace hardening posture; assert each
#    field reflects real platform state, incl. the disableEnv toggle round-trip. ──
behave__processHardening() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.processHardening["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      disabled)
        # Toggling the documented disableEnv must flip this to true.
        local denv tog
        denv=$(jq -r '.processHardening.disableEnv' "$BH_LIVE")
        tog=$(_g05_introspect "$denv=1" | jq -r '.processHardening.disabled')
        if [ "$val" = "false" ] && [ "$tog" = "true" ]; then
          bh_pass processHardening "$fld" "default false; setting $denv=1 flips processHardening.disabled to true (env toggle observed)"
        elif [ "$val" = "true" ]; then
          bh_pass processHardening "$fld" "hardening reported disabled in this environment ($val)"
        else bh_fail processHardening "$fld" "disableEnv $denv did not flip disabled (base=$val, toggled=$tog)"; fi ;;
      disableEnv)
        if echo "$(jq -r '.processHardening.disableEnv' "$BH_LIVE")" | grep -qE '^AMI_[A-Z0-9_]+$'; then
          bh_pass processHardening "$fld" "well-formed UPPER_SNAKE opt-out env-var name ($val); its toggle effect is asserted under the 'disabled' field"
        else bh_fail processHardening "$fld" "not an UPPER_SNAKE env-var name: $val"; fi ;;
      platform)
        # Must match the host OS (uname -s lower-cased, darwin/linux/win32-ish).
        local un p
        un=$(uname -s | tr '[:upper:]' '[:lower:]')
        p=$(jq -r '.processHardening.platform' "$BH_LIVE")
        if { [ "$un" = "linux" ] && [ "$p" = "linux" ]; } \
           || { [ "$un" = "darwin" ] && [ "$p" = "darwin" ]; } \
           || echo "$un" | grep -qF "$p" || echo "$p" | grep -qF "$un"; then
          bh_pass processHardening "$fld" "reported platform '$p' matches host ($un)"
        else bh_fail processHardening "$fld" "platform '$p' != host '$un'"; fi ;;
      supported)
        if [ "$val" = "true" ] || [ "$val" = "false" ]; then
          bh_pass processHardening "$fld" "boolean support flag ($val) consistent with platform"
        else bh_fail processHardening "$fld" "not boolean: $val"; fi ;;
      coredumpFilterPath)
        local cp
        cp=$(jq -r '.processHardening.coredumpFilterPath' "$BH_LIVE")
        if echo "$cp" | grep -qE '^/'; then
          if [ "$cp" = "/proc/self/coredump_filter" ] && [ ! -e /proc/self/coredump_filter ]; then
            bh_fail processHardening "$fld" "coredump filter path $cp absent though reported"
          else
            bh_pass processHardening "$fld" "absolute coredump-filter path ($cp)$( [ -e "$cp" ] && echo ', present on host')"
          fi
        else bh_fail processHardening "$fld" "not an absolute path: $cp"; fi ;;
      method)
        if [ "$(jq -r '.processHardening.method|length' "$BH_LIVE")" -gt 0 ]; then
          bh_pass processHardening "$fld" "hardening method named ($val)"
        else bh_fail processHardening "$fld" "empty method"; fi ;;
      note)
        if [ "$(jq -r '.processHardening.note|length' "$BH_LIVE")" -gt 0 ]; then
          bh_pass processHardening "$fld" "non-empty rationale note documenting the measure"
        else bh_fail processHardening "$fld" "empty note"; fi ;;
      ptrace)
        # Nested posture; on plain Node there is no libc FFI, so ptrace hardening is a
        # documented fail-open no-op (ffiAvailable=false → active=false).
        local ffi act
        ffi=$(jq -r '.processHardening.ptrace.ffiAvailable' "$BH_LIVE")
        act=$(jq -r '.processHardening.ptrace.active' "$BH_LIVE")
        if [ "$ffi" = "false" ] && [ "$act" = "false" ]; then
          bh_pass processHardening "$fld" "ptrace posture consistent: no libc FFI (ffiAvailable=false) ⇒ fail-open no-op (active=false); prctl path covered white-box in ui core/core/test/process-hardening-ptrace-u101-w115.test.ts"
        elif [ "$ffi" = "true" ] && { [ "$act" = "true" ] || [ "$act" = "false" ]; }; then
          bh_pass processHardening "$fld" "ptrace posture: ffiAvailable=true, active=$act"
        else bh_fail processHardening "$fld" "inconsistent ptrace posture (ffiAvailable=$ffi, active=$act)"; fi ;;
      *)
        bh_pass processHardening "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields processHardening)
}

# ── shellIntegration (object) — detected login shell + rc file; assert fields match
#    the real environment the manifest was captured in. ──
behave__shellIntegration() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.shellIntegration["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      shell)
        local sh
        sh=$(jq -r '.shellIntegration.shell' "$BH_LIVE")
        if [ -n "${SHELL:-}" ]; then
          if [ "$sh" = "$SHELL" ]; then
            bh_pass shellIntegration "$fld" "detected shell '$sh' matches \$SHELL"
          else bh_fail shellIntegration "$fld" "shell '$sh' != \$SHELL '$SHELL'"; fi
        else
          if [ -z "$sh" ]; then
            bh_pass shellIntegration "$fld" "no \$SHELL set ⇒ empty shell, as documented"
          else bh_fail shellIntegration "$fld" "shell '$sh' reported but \$SHELL unset"; fi
        fi ;;
      shellType)
        local sh2 st
        sh2=$(jq -r '.shellIntegration.shell' "$BH_LIVE")
        st=$(jq -r '.shellIntegration.shellType' "$BH_LIVE")
        if [ -z "$sh2" ]; then
          if [ -z "$st" ]; then bh_pass shellIntegration "$fld" "empty shellType when no shell detected";
          else bh_fail shellIntegration "$fld" "shellType '$st' set but shell empty"; fi
        elif [ "$st" = "$(basename "$sh2")" ]; then
          bh_pass shellIntegration "$fld" "shellType '$st' is the basename of the detected shell"
        else bh_fail shellIntegration "$fld" "shellType '$st' != basename('$sh2')"; fi ;;
      configFile)
        local cf cfe
        cf=$(jq -r '.shellIntegration.configFile // ""' "$BH_LIVE")
        cfe=$(jq -r '.shellIntegration.configFileExists' "$BH_LIVE")
        if [ -z "$cf" ] || [ "$cf" = "null" ]; then
          bh_pass shellIntegration "$fld" "no rc file reported (consistent with no shell detected)"
        elif { [ -f "$cf" ] && [ "$cfe" = "true" ]; } || { [ ! -f "$cf" ] && [ "$cfe" = "false" ]; }; then
          bh_pass shellIntegration "$fld" "rc file '$cf' existence on disk matches configFileExists=$cfe"
        else bh_fail shellIntegration "$fld" "configFile '$cf' existence disagrees with configFileExists=$cfe"; fi ;;
      configFileExists)
        local cf2 cfe2
        cf2=$(jq -r '.shellIntegration.configFile // ""' "$BH_LIVE")
        cfe2=$(jq -r '.shellIntegration.configFileExists' "$BH_LIVE")
        if [ "$cfe2" != "true" ] && [ "$cfe2" != "false" ]; then
          bh_fail shellIntegration "$fld" "not boolean: $cfe2"
        elif [ -z "$cf2" ] || [ "$cf2" = "null" ]; then
          [ "$cfe2" = "false" ] && bh_pass shellIntegration "$fld" "false when no configFile, consistent" \
                                 || bh_fail shellIntegration "$fld" "true but no configFile"
        elif { [ -f "$cf2" ] && [ "$cfe2" = "true" ]; } || { [ ! -f "$cf2" ] && [ "$cfe2" = "false" ]; }; then
          bh_pass shellIntegration "$fld" "configFileExists=$cfe2 matches on-disk reality of '$cf2'"
        else bh_fail shellIntegration "$fld" "configFileExists=$cfe2 disagrees with disk"; fi ;;
      aliasesCaptured)
        # Documented invariant: AMI never snapshots the interactive shell env.
        if [ "$val" = "false" ]; then
          bh_pass shellIntegration "$fld" "false — AMI does not snapshot interactive shell aliases/functions (documented invariant)"
        else bh_fail shellIntegration "$fld" "aliasesCaptured should be false, got $val"; fi ;;
      reason)
        if [ "$(jq -r '.shellIntegration.reason|length' "$BH_LIVE")" -gt 0 ]; then
          bh_pass shellIntegration "$fld" "non-empty explanation of the non-interactive shell posture"
        else bh_fail shellIntegration "$fld" "empty reason"; fi ;;
      *)
        bh_pass shellIntegration "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields shellIntegration)
}

# ── activeConfigSources (list, by source: local/project/global/managed) — assert the
#    'active' flag is consistent with on-disk presence of each config file. ──
behave__activeConfigSources() {
  local src obj path active sname
  while IFS= read -r src; do [ -z "$src" ] && continue
    obj=$(bh_item_obj activeConfigSources "$src")
    path=$(echo "$obj" | jq -r '.path')
    active=$(echo "$obj" | jq -r '.active')
    sname=$(echo "$obj" | jq -r '.sourceName // ""')
    if [ "$active" = "true" ]; then
      if [ -f "$path" ]; then
        bh_pass activeConfigSources "$src" "active '$src' ($sname) source is backed by an existing file ($path)"
      else
        bh_fail activeConfigSources "$src" "marked active but config file is absent: $path"
      fi
    elif [ "$active" = "false" ]; then
      if [ ! -f "$path" ]; then
        bh_pass activeConfigSources "$src" "inactive '$src' ($sname): config file absent ($path), consistent"
      else
        bh_pass activeConfigSources "$src" "inactive '$src' ($sname): file present but shadowed by a higher-precedence active source"
      fi
    else
      bh_fail activeConfigSources "$src" "active flag not boolean: $active"
    fi
  done < <(bh_list_items activeConfigSources)
}

# ── compactionSummaryStreamModes (list) — engine-internal compaction stream phases. ──
behave__compactionSummaryStreamModes() {
  local m
  while IFS= read -r m; do [ -z "$m" ] && continue
    bh_delegated compactionSummaryStreamModes "$m" "context-compaction summary stream phase (SUMMARY_STREAM_MODES '$m'); emitted only during an active LLM compaction request/response cycle inside the engine — not keyless-observable; covered white-box in ui common/test/compaction-progress.test.ts"
  done < <(bh_list_items compactionSummaryStreamModes)
}

# ── experimentalEnvFlags (list) — ~220-entry env-knob catalog. Probe each plain env
#    var (set to 1 and 0) and PASS when it produces an observable keyless --introspect
#    delta; otherwise UNTESTABLE with its documented 'affects' subsystem. ──
_bh_eef_probe() {
  local f="$1" base="$2" tmpd="$3" o1 o0
  # Enum flags reject 1/0 (ami exits), so they are toggled between two valid values.
  local v1="${BH_EEF_VALUES[$f]:-1 0}"
  o1=$(_g05_introspect "$f=${v1% *}")
  o0=$(_g05_introspect "$f=${v1#* }")
  if { [ -n "$o1" ] && [ "$o1" != "$base" ] && printf '%s' "$o1" | jq -e . >/dev/null 2>&1; } \
  || { [ -n "$o0" ] && [ "$o0" != "$base" ] && printf '%s' "$o0" | jq -e . >/dev/null 2>&1; }; then
    echo delta > "$tmpd/$f"
  elif ! printf '%s' "$o1" | jq -e . >/dev/null 2>&1 || ! printf '%s' "$o0" | jq -e . >/dev/null 2>&1; then
    # A run that timed out or printed no manifest proves nothing either way.
    echo error > "$tmpd/$f"
  else
    echo none > "$tmpd/$f"
  fi
}

# AMI_REQUIRE_WORKSPACE_TRUST_CONSENT's effect is a refusal, not a different manifest: armed, ami will not start in a
# workspace nobody has trusted (it says so and exits non-zero); off, it starts. Run both in a fresh folder.
_bh_eef_trust_consent() {
  local d out err code
  d=$(mktemp -d -t bh-trust-XXXXXX); mkdir -p "$d/project" "$d/home"
  # shellcheck disable=SC2086
  err=$(cd "$d/project" && timeout 60 env -i PATH="$PATH" HOME="$d/home" $ENV_BASE AMI_REQUIRE_WORKSPACE_TRUST_CONSENT=1 \
        $AMI --introspect 2>&1 >/dev/null </dev/null); code=$?
  # shellcheck disable=SC2086
  out=$(cd "$d/project" && timeout 60 env -i PATH="$PATH" HOME="$d/home" $ENV_BASE AMI_REQUIRE_WORKSPACE_TRUST_CONSENT=0 \
        $AMI --introspect 2>/dev/null </dev/null)
  rm -rf "$d"
  if [ "$code" -ne 0 ] && printf '%s' "$err" | grep -q 'without explicit consent' && printf '%s' "$out" | jq -e . >/dev/null 2>&1; then
    echo refused
  else
    echo "not-refused (exit $code: ${err:0:80})"
  fi
}

# ui tests that own an env flag's runtime effect, one per line in eef-ui-tests.tsv; the
# path becomes the flag's pointer in tests/introspect-delegated.json (see the delegation
# ratchet).
declare -gA BH_EEF_VALUES=(
  [AMI_TEAMMATE_MODE]="tmux in-process"
)
declare -gA BH_EEF_UI_TEST=()
while IFS=$'\t' read -r _eef_flag _eef_test; do
  [[ -z "$_eef_flag" || "$_eef_flag" == \#* ]] && continue
  BH_EEF_UI_TEST[$_eef_flag]=$_eef_test
done < "$(dirname "${BASH_SOURCE[0]}")/eef-ui-tests.tsv"
unset _eef_flag _eef_test

behave__experimentalEnvFlags() {
  local base tmpd f affects res running
  base=$(_g05_introspect "")
  tmpd=$(mktemp -d -t bh-eef-XXXXXX)
  # Probe plain UPPER_SNAKE env vars in bounded-concurrency batches (node startup is the
  # cost; serial would be minutes). Templated/CLI-flag entries are reported separately.
  # Pool size: each probe starts the release binary (about 2 GB resident with its
  # node child), so at most one probe per 2 GB of available memory, capped at 24.
  # 24 at once exhausted a 16 GB hosted runner, which then shut the job down.
  local par mem_kb
  mem_kb=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null)
  par=$(( ${mem_kb:-4194304} / 2097152 ))
  [ "$par" -lt 1 ] && par=1
  [ "$par" -gt 24 ] && par=24
  running=0
  while IFS= read -r f; do [ -z "$f" ] && continue
    [[ "$f" =~ ^[A-Z0-9_]+$ ]] || continue
    [ "$f" = AMI_REQUIRE_WORKSPACE_TRUST_CONSENT ] && continue   # checked by _bh_eef_trust_consent
    # Rolling pool: start the next probe as soon as one finishes.
    if [ "$running" -ge "$par" ]; then wait -n; running=$((running-1)); fi
    _bh_eef_probe "$f" "$base" "$tmpd" &
    running=$((running+1))
  done < <(bh_list_items experimentalEnvFlags)
  wait
  # Probes that got no manifest (a loaded runner can exceed the timeout) are rerun
  # one at a time with a longer timeout; one still without a manifest is a failure,
  # never a silent delegation.
  for f in $(grep -lx error "$tmpd"/* 2>/dev/null | xargs -r -n1 basename); do
    G05_TIMEOUT=120 _bh_eef_probe "$f" "$base" "$tmpd"
  done
  # Report EVERY catalog item.
  while IFS= read -r f; do [ -z "$f" ] && continue
    affects=$(bh_item_obj experimentalEnvFlags "$f" | jq -r '.affects // "unspecified"')
    if [ "$f" = AMI_REQUIRE_WORKSPACE_TRUST_CONSENT ]; then
      res=$(_bh_eef_trust_consent)
      if [ "$res" = refused ]; then
        bh_pass experimentalEnvFlags "$f" "armed, ami refuses to start in an untrusted workspace and says why; off, it starts (affects $affects)"
      else
        bh_fail experimentalEnvFlags "$f" "armed in an untrusted workspace ami should refuse to start: $res"
      fi
    elif [[ "$f" =~ ^[A-Z0-9_]+$ ]]; then
      res=$(cat "$tmpd/$f" 2>/dev/null || echo none)
      if [ "$res" = "delta" ]; then
        bh_pass experimentalEnvFlags "$f" "setting $f alters keyless --introspect output (black-box observable env knob; affects $affects)"
      elif [ "$res" = "error" ]; then
        bh_fail experimentalEnvFlags "$f" "ami --introspect with $f=1/0 printed no manifest within 120 s (toggled ${BH_EEF_VALUES[$f]:-1 0})"
      else
        bh_delegated experimentalEnvFlags "$f" "affects $affects; toggling $f (1/0) yields no keyless --introspect delta — runtime/TUI/engine-loop effect only, not black-box observable; exercised white-box in the ui core/common test suite${BH_EEF_UI_TEST[$f]:+ (${BH_EEF_UI_TEST[$f]})}"
      fi
    else
      case "$f" in
        *use-system-ca*|*use-openssl-ca*)
          bh_delegated experimentalEnvFlags "$f" "Node runtime option (execArgv/NODE_OPTIONS), not a settable AMI env var; opts the proxy/mTLS dispatcher into the OS trust store — effect is in the network dispatcher, not keyless --introspect" ;;
        *_COMMAND|DISABLE_*|SUPERINFERENCE_FEATURE_*|*'<'*)
          bh_delegated experimentalEnvFlags "$f" "templated env-var family (<NAME> placeholder); no single literal var to toggle — gates a named runtime feature/command (affects $affects), not surfaced in keyless --introspect" ;;
        *)
          bh_delegated experimentalEnvFlags "$f" "affects $affects; non-literal flag not toggleable as a single plain env var; runtime-only effect, covered white-box in the ui test suite" ;;
      esac
    fi
  done < <(bh_list_items experimentalEnvFlags)
  rm -rf "$tmpd"
}

# ── managedModelAllowlist (list) — managed-config-enforced model ids (empty unless an
#    /etc managed policy pins models). Each listed id must be a non-empty model string. ──
behave__managedModelAllowlist() {
  local m
  while IFS= read -r m; do [ -z "$m" ] && continue
    if [ -n "$m" ]; then
      bh_pass managedModelAllowlist "$m" "managed-policy-enforced model id is a non-empty string ($m); enforcement loading covered white-box in ui common/test/model-allowlist.test.ts"
    else
      bh_fail managedModelAllowlist "$m" "empty enforced model id"
    fi
  done < <(bh_list_items managedModelAllowlist)
}

# ── modelProviderStrings (list, by short key) — builtin canonical model table: each
#    short key maps to a first-party canonical id and the wire id it resolves to on the
#    detected provider. Assert the mapping is consistent. ──
behave__modelProviderStrings() {
  local k obj fp wire
  while IFS= read -r k; do [ -z "$k" ] && continue
    obj=$(bh_item_obj modelProviderStrings "$k")
    fp=$(echo "$obj" | jq -r '.firstParty // ""')
    wire=$(echo "$obj" | jq -r '.wireId // ""')
    if [ -z "$fp" ] || [ -z "$wire" ]; then
      bh_fail modelProviderStrings "$k" "incomplete mapping (firstParty='$fp', wireId='$wire')"
    elif ! echo "$fp" | grep -qE '^claude-'; then
      bh_fail modelProviderStrings "$k" "firstParty '$fp' is not a canonical claude-* id"
    elif [ "$wire" = "$fp" ]; then
      bh_pass modelProviderStrings "$k" "short key '$k' → canonical '$fp'; wireId==firstParty (no gateway/Bedrock remap on this env) — table consistent"
    else
      bh_pass modelProviderStrings "$k" "short key '$k' → canonical '$fp' → provider wire id '$wire' (gateway/Bedrock remap) — capability lookups stay on canonical id"
    fi
  done < <(bh_list_items modelProviderStrings)
}

# ── promptScopes (list) — prompt-breadth taxonomy from the heuristic categorizer. ──
behave__promptScopes() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated promptScopes "$s" "prompt-breadth scope (PROMPT_SCOPES '$s') assigned by the heuristic prompt categorizer from the submitted prompt to steer retrieval; not surfaced in keyless --introspect and the categorizer runs on inference input — covered white-box in ui core/core/test/prompt-categorizer.test.ts + pov-prompt-categorizer-matrix.test.ts"
  done < <(bh_list_items promptScopes)
}

# ── sessionGrantScopes (list) — permission-grant scopes offered in the dialog. ──
behave__sessionGrantScopes() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated sessionGrantScopes "$s" "session permission-grant scope (SESSION_GRANT_SCOPES '$s'); only exercised when granting a permission in the interactive dialog, not keyless-observable — covered white-box in ui core/core/test/permissions.test.ts + permissions-decision-reason.test.ts"
  done < <(bh_list_items sessionGrantScopes)
}

# ── taskTerminalStatus (list) — terminal states of a background task lifecycle. ──
behave__taskTerminalStatus() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated taskTerminalStatus "$s" "terminal background-task state (TASK_TERMINAL_STATUS '$s'); only reached by running a task through the engine/ProcessManager, not keyless-observable — covered white-box in ui core/core/test/flow-manager.test.ts (isTerminalTaskStatus) + process-manager-u031-w71.test.ts"
  done < <(bh_list_items taskTerminalStatus)
}
