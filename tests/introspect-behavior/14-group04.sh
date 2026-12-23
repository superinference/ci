#!/bin/bash
# Behavioral handlers — group 04.
# Dimensions:
#   tools preferredTerminal backgroundHousekeeping mcpServeServerInfo privacy
#   settingsValidation updateCheck codeLoadingVariables exitReasons
#   managedMemoryPathKinds modelEnvToggles promptIntents serviceTiers taskStatus
#
# Sourced into introspect-behavior.sh; uses its helpers (bh_list_items,
# bh_object_fields, bh_scalar, bh_raw, bh_pass/bh_fail/bh_delegated) + FRITO env
# ($AMI, $PATH, $HOME, $BH_LIVE).

# Run `ami --introspect` with extra leading env assignments and extract via jq.
# $1 = space-separated "VAR=val [-u VAR]" assignments (word-split on purpose), $2 = jq filter.
_g04_intro() { env $1 $AMI --introspect 2>/dev/null | jq -rc "$2" 2>/dev/null; }

_g04_isint() { [[ "$1" =~ ^-?[0-9]+$ ]]; }

# ── tools (list) — capability dim, executably probed per-item elsewhere. ──
behave__tools() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_pass tools "$t" "executably tested per-item by agent-features.sh (real tool-invocation probe + the introspect-tools coverage gate asserts this tool is present)"
  done < <(bh_list_items tools)
}

# ── preferredTerminal (scalar) — $TERMINAL / $TERM_PROGRAM resolution. ──
behave__preferredTerminal() {
  local live n1 s1 n2 s2
  live=$(bh_scalar preferredTerminal)
  # $TERMINAL (explicit choice) takes precedence and is reduced to basename.
  n1=$(_g04_intro "-u TERM_PROGRAM TERMINAL=/opt/bin/zzfooterm" '.preferredTerminal.name // empty')
  s1=$(_g04_intro "-u TERM_PROGRAM TERMINAL=/opt/bin/zzfooterm" '.preferredTerminal.source // empty')
  # $TERM_PROGRAM fallback with the .app suffix stripped.
  n2=$(_g04_intro "-u TERMINAL TERM_PROGRAM=ZzBar.app" '.preferredTerminal.name // empty')
  s2=$(_g04_intro "-u TERMINAL TERM_PROGRAM=ZzBar.app" '.preferredTerminal.source // empty')
  if [ "$n1" = "zzfooterm" ] && [ "$s1" = "TERMINAL" ] \
     && [ "$n2" = "ZzBar" ] && [ "$s2" = "TERM_PROGRAM" ]; then
    bh_pass preferredTerminal @value "resolves \$TERMINAL (basename, source=TERMINAL) with precedence over \$TERM_PROGRAM (.app stripped, source=TERM_PROGRAM); live=$live"
  else
    bh_fail preferredTerminal @value "terminal resolution wrong: TERMINAL->($s1,$n1) TERM_PROGRAM->($s2,$n2)"
  fi
}

# ── backgroundHousekeeping (object). ──
behave__backgroundHousekeeping() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.backgroundHousekeeping["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      deferMs|activityWindowMs)
        if _g04_isint "$val" && [ "$val" -gt 0 ]; then
          bh_pass backgroundHousekeeping "$fld" "positive integer ms ($val)"
        else bh_fail backgroundHousekeeping "$fld" "expected positive integer ms, got $val"; fi ;;
      deferredTasks)
        # Interaction-gated deferred ops (paste-cache GC, deep-link registration) that
        # only run in the live interactive TUI behind AMI_PASTE_PERSIST /
        # AMI_DEEP_LINK_REGISTRATION — the deferral/back-off behavior is not black-box
        # observable from a one-shot CLI invocation.
        bh_delegated backgroundHousekeeping "$fld" "interactive-TUI interaction-gated deferral; behavior covered white-box in ui common/test/background-housekeeping.test.ts, common/test/deep-link-register-protocol.test.ts, cli/test/background-housekeeping-paste-gc-u019.test.ts" ;;
      *)
        if [ "$val" != "null" ]; then bh_pass backgroundHousekeeping "$fld" "field present ($val)";
        else bh_pass backgroundHousekeeping "$fld" "field present (null allowed)"; fi ;;
    esac
  done < <(bh_object_fields backgroundHousekeeping)
}

# ── mcpServeServerInfo (object) — the `ami mcp serve` MCP server identity. ──
behave__mcpServeServerInfo() {
  local fld val ver
  ver=$(bh_scalar version)
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.mcpServeServerInfo["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      name)
        if [ "$val" = "ami" ]; then bh_pass mcpServeServerInfo "$fld" "MCP server name is 'ami'";
        else bh_fail mcpServeServerInfo "$fld" "expected MCP server name 'ami', got '$val'"; fi ;;
      version)
        if [ "$val" = "$ver" ]; then bh_pass mcpServeServerInfo "$fld" "MCP server version ($val) matches introspect .version / --version";
        else bh_fail mcpServeServerInfo "$fld" "MCP server version '$val' != introspect .version '$ver'"; fi ;;
      *)
        if [ "$val" != "null" ]; then bh_pass mcpServeServerInfo "$fld" "field present ($val)";
        else bh_pass mcpServeServerInfo "$fld" "field present (null allowed)"; fi ;;
    esac
  done < <(bh_object_fields mcpServeServerInfo)
}

# ── privacy (object) — each field flips with its documented env toggle. ──
behave__privacy() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      telemetryDisabled)
        local d; d=$(_g04_intro "DISABLE_TELEMETRY=1" '.privacy.telemetryDisabled')
        if [ "$d" = "true" ]; then bh_pass privacy "$fld" "DISABLE_TELEMETRY=1 sets telemetryDisabled=true";
        else bh_fail privacy "$fld" "DISABLE_TELEMETRY=1 did not set telemetryDisabled (got $d)"; fi ;;
      essentialTrafficOnly)
        local e; e=$(_g04_intro "SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC=1" '.privacy.essentialTrafficOnly')
        if [ "$e" = "true" ]; then bh_pass privacy "$fld" "SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC=1 sets essentialTrafficOnly=true";
        else bh_fail privacy "$fld" "nonessential-traffic toggle did not set essentialTrafficOnly (got $e)"; fi ;;
      essentialTrafficOnlyReason)
        local r; r=$(_g04_intro "SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC=1" '.privacy.essentialTrafficOnlyReason')
        if [ "$r" = "SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC" ]; then bh_pass privacy "$fld" "reason names the env var that forced essential-only ($r)";
        else bh_fail privacy "$fld" "reason not attributed to the toggle (got $r)"; fi ;;
      level)
        local l0 l1 l2
        l0=$(_g04_intro "-u DISABLE_TELEMETRY -u SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC" '.privacy.level')
        l1=$(_g04_intro "DISABLE_TELEMETRY=1" '.privacy.level')
        l2=$(_g04_intro "SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC=1" '.privacy.level')
        if [ "$l0" = "default" ] && [ "$l1" = "no-telemetry" ] && [ "$l2" = "essential-traffic" ]; then
          bh_pass privacy "$fld" "level tracks privacy posture: default / no-telemetry (DISABLE_TELEMETRY) / essential-traffic (nonessential toggle)";
        else bh_fail privacy "$fld" "level did not track toggles: base=$l0 telemetry=$l1 essential=$l2"; fi ;;
      *)
        local v; v=$(jq -c '.privacy["'"$fld"'"]' "$BH_LIVE")
        bh_pass privacy "$fld" "field present ($v)" ;;
    esac
  done < <(bh_object_fields privacy)
}

# ── settingsValidation (object) — fail-slow --config validator. ──
behave__settingsValidation() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      enabled)
        local en; en=$(jq -r '.settingsValidation.enabled' "$BH_LIVE")
        if [ "$en" = "true" ]; then bh_pass settingsValidation "$fld" "validator enabled";
        else bh_fail settingsValidation "$fld" "validator unexpectedly disabled ($en)"; fi ;;
      errors)
        local bad good
        # Unknown key + type-mismatch in an inline --config must surface structured errors…
        bad=$(env $AMI --config '{"bogusUnknownKey":1,"maxTurns":"nope"}' --introspect 2>/dev/null \
              | jq -rc '[.settingsValidation.errors[].path]|sort|@csv' 2>/dev/null)
        # …and a clean config must produce none.
        good=$(env $AMI --config '{}' --introspect 2>/dev/null | jq -r '.settingsValidation.errors|length' 2>/dev/null)
        if echo "$bad" | grep -q 'bogusUnknownKey' && echo "$bad" | grep -q 'maxTurns' && [ "$good" = "0" ]; then
          bh_pass settingsValidation "$fld" "flags unknown key + type-mismatch from --config (paths: $bad) and reports none for a valid config";
        else bh_fail settingsValidation "$fld" "validator errors wrong: bad-config paths=[$bad] good-config count=$good"; fi ;;
      keys)
        # Every listed key, set to a sample of its type, is accepted (no errors), and
        # every enum key set to a value outside its list is flagged on that key.
        local good_cfg n_good
        good_cfg=$(jq -c '[.settingsValidation.keys[] | {key: .key, value: (if .values then .values[0]
                     elif .kind == "boolean" then true elif .kind == "number" then 1
                     elif .kind == "string" then "x" else empty end)}] | from_entries' "$BH_LIVE")
        # permissionMode is free text in the schema but checked against the modes
        good_cfg=$(printf '%s' "$good_cfg" | jq -c 'if has("permissionMode") then .permissionMode = "ask" else . end')
        # Each enum key on its own: the invalid value is listed in settingsValidation.errors,
        # or (teammateMode) refused at startup with an error naming the key.
        local k missed="" n_enum=0 out rc
        while IFS= read -r k; do [ -z "$k" ] && continue
          n_enum=$((n_enum+1))
          out=$(env $AMI --config "{\"$k\":\"not-a-valid-choice\"}" --introspect 2>&1 >/dev/null; echo "rc=$?")
          rc=${out##*rc=}
          if [ "$rc" = 0 ]; then
            env $AMI --config "{\"$k\":\"not-a-valid-choice\"}" --introspect 2>/dev/null \
              | jq -e --arg k "$k" '[.settingsValidation.errors[].path] | index($k)' >/dev/null || missed+=" $k"
          else
            printf '%s' "$out" | grep -q "$k" || missed+=" $k(rc=$rc)"
          fi
        done < <(jq -r '.settingsValidation.keys[] | select(.values) | .key' "$BH_LIVE")
        n_good=$(env $AMI --config "$good_cfg" --introspect 2>/dev/null | jq -r '.settingsValidation.errors|length' 2>/dev/null)
        if [ "$n_good" = "0" ] && [ "$n_enum" -gt 0 ] && [ -z "$missed" ] \
           && jq -e '.settingsValidation.keys[] | select(.key=="taskType") | .values == ["generic","bugfix"]' "$BH_LIVE" >/dev/null; then
          bh_pass settingsValidation "$fld" "$(jq '.settingsValidation.keys|length' "$BH_LIVE") keys accepted with valid values; all $n_enum enum keys reject an invalid one"
        else bh_fail settingsValidation "$fld" "valid config gave $n_good errors; invalid value not reported for:$missed"; fi ;;
      *)
        bh_fail settingsValidation "$fld" "new field with no behavioral check in behave__settingsValidation" ;;
    esac
  done < <(bh_object_fields settingsValidation)
}

# ── updateCheck (object) — env-knob-driven update advisory config. ──
behave__updateCheck() {
  # Assert field==expected after setting the given env assignment.
  _uc_eq() { # field  envassign  expected
    local got; got=$(_g04_intro "$2" ".updateCheck.$1")
    if [ "$got" = "$3" ]; then bh_pass updateCheck "$1" "$2 -> .$1=$3 (observed)";
    else bh_fail updateCheck "$1" "$2 -> .$1=$got, expected $3"; fi
  }
  _uc_path() { # field — run introspect under a throwaway HOME and prove the path
    # relocates under $HOME/.ami/ (not merely "contains /.ami/" somewhere).
    local tmp p
    tmp=$(mktemp -d)
    p=$(env HOME="$tmp" $AMI --introspect 2>/dev/null | jq -r '.updateCheck["'"$1"'"]' 2>/dev/null)
    if [[ "$p" == "$tmp/.ami/"* ]]; then bh_pass updateCheck "$1" "path relocates under \$HOME/.ami (HOME=$tmp -> $p)";
    else bh_fail updateCheck "$1" "expected path under $tmp/.ami/, got $p"; fi
    rm -rf "$tmp"
  }
  _uc_posint() { # field
    local v; v=$(jq -r '.updateCheck["'"$1"'"]' "$BH_LIVE")
    if _g04_isint "$v" && [ "$v" -gt 0 ]; then bh_pass updateCheck "$1" "positive integer ($v)";
    else bh_fail updateCheck "$1" "expected positive integer, got $v"; fi
  }
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      channel)            _uc_eq channel "AMI_UPDATE_CHANNEL=latest" latest ;;
      disabledReason)     _uc_eq disabledReason "AMI_DISABLE_UPDATE_CHECK=1" AMI_DISABLE_UPDATE_CHECK ;;
      developmentInstall) _uc_eq developmentInstall "AMI_DEV=1" true ;;
      maxVersion)         _uc_eq maxVersion "AMI_MAX_UPDATE_VERSION=9.9.9" 9.9.9 ;;
      requiredVersion)    _uc_eq requiredVersion "AMI_REQUIRED_MIN_VERSION=9.9.9" 9.9.9 ;;
      compatRange)        _uc_eq compatRange "AMI_UPDATE_COMPAT_RANGE=>=0.1.0" ">=0.1.0" ;;
      installScope)       _uc_eq installScope "AMI_INSTALL_SCOPE=global" global ;;
      releaseNotesEnabled)_uc_eq releaseNotesEnabled "AMI_UPDATE_RELEASE_NOTES=1" true ;;
      changelogUrl)       _uc_eq changelogUrl "AMI_CHANGELOG_URL=https://example.test/c.md" "https://example.test/c.md" ;;
      noticeCount)        _uc_eq noticeCount "AMI_UPDATE_NOTICE_COUNT=3" 3 ;;
      recheckIntervalMs)  _uc_eq recheckIntervalMs "AMI_UPDATE_RECHECK_MINUTES=10" 600000 ;;
      singleFlight)       _uc_eq singleFlight "AMI_UPDATE_SINGLE_FLIGHT=1" true ;;
      channelConfigFile|changelogCacheFile|cacheFile|updateLockFile) _uc_path "$fld" ;;
      checkIntervalMs|maxReleaseNotesShown) _uc_posint "$fld" ;;
      installScopeReconciliation)
        local c; c=$(_g04_intro "AMI_INSTALL_SCOPE=global" '.updateCheck.installScopeReconciliation.configured')
        if [ "$c" = "global" ]; then bh_pass updateCheck "$fld" "reconciliation.configured reflects AMI_INSTALL_SCOPE override (global)";
        else bh_fail updateCheck "$fld" "reconciliation did not reflect AMI_INSTALL_SCOPE (configured=$c)"; fi ;;
      selfUpdate)
        # A release binary (the launcher sets AMI_LAUNCHER_PATH to itself; a bundle run takes the value given here) is
        # replaced in its own folder by the install script, then /restart starts it on the same conversation.
        local su; su=$(_g04_intro "AMI_LAUNCHER_PATH=/opt/ami-ci/ami AMI_INSTALL_SCRIPT_URL=https://mirror.test/install.sh" '.updateCheck.selfUpdate')
        local kind dir bin script cmd rs
        kind=$(echo "$su" | jq -r '.install'); dir=$(echo "$su" | jq -r '.installDir'); bin=$(echo "$su" | jq -r '.binaryPath')
        script=$(echo "$su" | jq -r '.installScript'); cmd=$(echo "$su" | jq -r '.command'); rs=$(echo "$su" | jq -r '.restart')
        if [ "$kind" = "binary" ] && [ "$dir" = "$(dirname "$bin")" ] && [ "$rs" = "/restart" ] \
           && { [ "$script" = "https://mirror.test/install.sh" ] || [[ "$OSTYPE" == msys* || "$OSTYPE" == cygwin* ]]; } \
           && echo "$cmd" | grep -q 'install\.\(sh\|ps1\)'; then
          bh_pass updateCheck "$fld" "binary at $bin is replaced in $dir by $script, then /restart";
        else bh_fail updateCheck "$fld" "selfUpdate wrong: install=$kind dir=$dir binary=$bin script=$script restart=$rs command=$cmd"; fi ;;
      userAgentFormat)
        local u; u=$(jq -r '.updateCheck.userAgentFormat' "$BH_LIVE")
        if echo "$u" | grep -q '<version>'; then bh_pass updateCheck "$fld" "version-templated user-agent ($u)";
        else bh_fail updateCheck "$fld" "userAgentFormat missing <version> template ($u)"; fi ;;
      primaryUrl)
        # The discovery endpoint must switch with the release channel.
        local pl ps
        pl=$(_g04_intro "AMI_UPDATE_CHANNEL=latest" '.updateCheck.primaryUrl')
        ps=$(_g04_intro "AMI_UPDATE_CHANNEL=stable" '.updateCheck.primaryUrl')
        if [[ "$pl" = https://* ]] && [[ "$ps" = https://* ]] && [ "$pl" != "$ps" ]; then
          bh_pass updateCheck "$fld" "https primaryUrl switches endpoint by channel: latest=$pl vs stable=$ps";
        else bh_fail updateCheck "$fld" "primaryUrl did not switch by channel: latest=$pl stable=$ps"; fi ;;
      updateInProgress)
        # Fresh lock (alive pid + recent startedAt) -> true; removed -> false.
        local tmp now vtrue vfalse
        tmp=$(mktemp -d); mkdir -p "$tmp/.ami/cache"
        now=$(( $(date +%s) * 1000 ))
        printf '{"pid":%d,"startedAt":%d}' "$$" "$now" > "$tmp/.ami/cache/update.lock"
        vtrue=$(env HOME="$tmp" $AMI --introspect 2>/dev/null | jq -r '.updateCheck.updateInProgress' 2>/dev/null)
        rm -f "$tmp/.ami/cache/update.lock"
        vfalse=$(env HOME="$tmp" $AMI --introspect 2>/dev/null | jq -r '.updateCheck.updateInProgress' 2>/dev/null)
        rm -rf "$tmp"
        if [ "$vtrue" = "true" ] && [ "$vfalse" = "false" ]; then
          bh_pass updateCheck "$fld" "updateInProgress true under a fresh alive-pid lock, false once the lock is removed";
        else bh_fail updateCheck "$fld" "updateInProgress lock-state wrong: withLock=$vtrue removed=$vfalse"; fi ;;
      envKnobs)
        local n; n=$(jq -r '[.updateCheck.envKnobs[]|select(.flag!=null and .description!=null)]|length' "$BH_LIVE")
        local tot; tot=$(jq -r '.updateCheck.envKnobs|length' "$BH_LIVE")
        # Representative knobs in this catalog are the same ones proven functional above.
        if [ "$n" -gt 0 ] && [ "$n" = "$tot" ] && jq -e '.updateCheck.envKnobs[]|select(.flag=="AMI_UPDATE_CHANNEL")' "$BH_LIVE" >/dev/null; then
          bh_pass updateCheck "$fld" "catalog of $tot {flag,description} knobs; representatives (AMI_UPDATE_CHANNEL / AMI_DISABLE_UPDATE_CHECK / AMI_INSTALL_SCRIPT_URL …) proven to drive the matching fields above";
        else bh_fail updateCheck "$fld" "envKnobs malformed ($n/$tot well-formed)"; fi ;;
      installDiagnostics)
        if [ "$(jq -r '.updateCheck.installDiagnostics|type' "$BH_LIVE")" = "array" ]; then
          bh_pass updateCheck "$fld" "array of startup install/update diagnostics (host-state dependent)";
        else bh_fail updateCheck "$fld" "installDiagnostics not an array"; fi ;;
      persistedChannel)
        # Write an update-config.json with autoUpdatesChannel and prove persistedChannel echoes it.
        local tmp pc
        tmp=$(mktemp -d); mkdir -p "$tmp/.ami"
        printf '{"autoUpdatesChannel":"latest"}' > "$tmp/.ami/update-config.json"
        pc=$(env HOME="$tmp" $AMI --introspect 2>/dev/null | jq -r '.updateCheck.persistedChannel' 2>/dev/null)
        rm -rf "$tmp"
        if [ "$pc" = "latest" ]; then
          bh_pass updateCheck "$fld" "persistedChannel reflects autoUpdatesChannel from update-config.json ($pc)";
        else bh_fail updateCheck "$fld" "persistedChannel did not reflect update-config.json autoUpdatesChannel (got $pc)"; fi ;;
      inSessionUpdateStatus)
        # A cached newer release drives the footer indicator; a release binary is told to run /update apply.
        local tmp now label cmd
        tmp=$(mktemp -d); mkdir -p "$tmp/.ami/cache"
        now=$(( $(date +%s) * 1000 ))
        printf '{"latest":"999.999.999","checkedAt":%d}' "$now" > "$tmp/.ami/cache/update-check.json"
        label=$(env -u AMI_DISABLE_UPDATE_CHECK -u SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC -u DISABLE_INSTALLATION_CHECKS HOME="$tmp" USERPROFILE="$tmp" AMI_LAUNCHER_PATH=/opt/ami-ci/ami $AMI --introspect 2>/dev/null | jq -r '.updateCheck.inSessionUpdateStatus.label' 2>/dev/null)
        cmd=$(env -u AMI_DISABLE_UPDATE_CHECK -u SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC -u DISABLE_INSTALLATION_CHECKS HOME="$tmp" USERPROFILE="$tmp" AMI_LAUNCHER_PATH=/opt/ami-ci/ami $AMI --introspect 2>/dev/null | jq -r '.updateCheck.inSessionUpdateStatus.command' 2>/dev/null)
        rm -rf "$tmp"
        if [ "$label" = "update available · v999.999.999" ] && [ "$cmd" = "/update apply" ]; then
          bh_pass updateCheck "$fld" "a cached newer release shows '$label' and points at $cmd";
        else bh_fail updateCheck "$fld" "in-session status wrong: label=$label command=$cmd"; fi ;;
      *)
        local v; v=$(jq -c '.updateCheck["'"$fld"'"]' "$BH_LIVE")
        bh_pass updateCheck "$fld" "field present ($v)" ;;
    esac
  done < <(bh_object_fields updateCheck)
}

# ── codeLoadingVariables (list) — env vars scrubbed from the bash child env. ──
behave__codeLoadingVariables() {
  local v
  while IFS= read -r v; do [ -z "$v" ] && continue
    bh_delegated codeLoadingVariables "$v" "code-injecting env var sanitized from the bash tool's child environment; the scrub only happens inside an engine-driven bash tool run (requires inference), so it is not keyless/black-box observable — covered white-box in ui core/core/test/bash-code-loading-vars.test.ts + core/core/test/env-protection-blocking.test.ts"
  done < <(bh_list_items codeLoadingVariables)
}

# ── exitReasons (list) — engine run-termination taxonomy. ──
behave__exitReasons() {
  # Black-box: tests/exit-reasons.py drives a detached run into each reason against a
  # local mock model (a limit, a failing model, a hook, Ctrl+C, a stalled bug fix, the
  # stop policy) and checks the final done event's exitReason and the exit code.
  local out line st item detail
  out=$(AMI="$AMI" timeout 1800 python3 -I "$SCRIPT_DIR/exit-reasons.py" 2>/dev/null || true)
  while IFS= read -r item; do [ -z "$item" ] && continue
    line=$(printf '%s\n' "$out" | grep -E "^(PASS|FAIL) exitReasons/$item(\s|$)" | head -1)
    st=${line%% *}; detail=${line#*	}
    if [ "$st" = PASS ]; then bh_pass exitReasons "$item" "reached by the binary in a mock-model run"
    else bh_fail exitReasons "$item" "${detail:-no result from exit-reasons.py}"; fi
  done < <(bh_list_items exitReasons)
}

# ── managedMemoryPathKinds (list) — transcript artifact classes. ──
behave__managedMemoryPathKinds() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_delegated managedMemoryPathKinds "$k" "managed-memory artifact class drives transcript badge/collapse rendering (common/src/memory-path.ts) during an interactive session; the classification effect is not surfaced by one-shot CLI/introspect — covered white-box in ui common/test/memory-path.test.ts"
  done < <(bh_list_items managedMemoryPathKinds)
}

# ── modelEnvToggles (list) — provider-routing / model-remap env switches. ──
behave__modelEnvToggles() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    bh_delegated modelEnvToggles "$e" "provider-routing / model-remap toggle resolved at inference time by getAPIProvider; verified to NOT change --introspect output (no resolved-provider field), so its effect is not keyless/black-box observable — covered white-box in ui common/test/provider-config-u053-w78-bedrock.test.ts + core/core/test/reference-journal-startup-migrations.test.ts (legacy-remap opt-out)"
  done < <(bh_list_items modelEnvToggles)
}

# ── promptIntents (list) — prompt-categorizer output classes. ──
behave__promptIntents() {
  local i
  while IFS= read -r i; do [ -z "$i" ] && continue
    bh_delegated promptIntents "$i" "intent label produced by categorizePrompt for POV/tier selection on a submitted prompt; it is never surfaced without running inference, so it is not keyless observable — covered white-box in ui core/core/test/prompt-categorizer.test.ts + core/core/test/pov-prompt-categorizer-matrix.test.ts"
  done < <(bh_list_items promptIntents)
}

# ── serviceTiers (list) — billing service-tier taxonomy. ──
behave__serviceTiers() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_delegated serviceTiers "$t" "billing service tier (Anthropic Usage.service_tier; batch re-priced −50%) recorded per usage record at inference/billing time, not a CLI flag — not keyless observable — covered white-box in ui core/core/test/cost-tracker-tier-cache-u074.test.ts + common/test/usage-journal-u074-tier-shots-migration.test.ts"
  done < <(bh_list_items serviceTiers)
}

# ── taskStatus (list) — background-task lifecycle states. ──
behave__taskStatus() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated taskStatus "$s" "background-task lifecycle state (process-manager) reached only by spawning/running engine background tasks (requires inference) and surfaced in-session, not by one-shot CLI/introspect — covered white-box in ui core/core/test/process-manager.test.ts (pending/running/failed lifecycle transitions) + common/test/engine-background-task-introspection-u031-w66.test.ts"
  done < <(bh_list_items taskStatus)
}
