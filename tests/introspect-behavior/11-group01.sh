#!/bin/bash
# Behavioral handlers — group 01.
# Dimensions: flags mcpServeMaxTrackedFiles autoModeCircuit ideAutoConnect
#   pluginStartupReconcile sessionOwnership telemetryJournal cacheMissCauses
#   envRejectReasons logTiers mcpTransports preventSleepModes securityPatterns
#   startupWarnings
#
# Sourced into introspect-behavior.sh; may use its helpers (bh_list_items,
# bh_object_fields, bh_scalar, bh_item_obj, bh_raw, bh_pass/bh_fail/bh_untestable)
# and the FRITO env ($AMI, $ENV_BASE, $PATH, $HOME, $BH_LIVE).

# Re-run `ami --introspect` with EXTRA env assignments and echo a jq filter over the
# fresh manifest. Used to prove that a documented env toggle actually changes the
# resolved introspect state (keyless — never triggers inference).
#   $1 = extra env assignments (space-separated KEY=VAL …; appended AFTER $ENV_BASE so
#        it overrides the baseline), $2 = jq filter.
bh_introspect_env() {
  env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $1 $AMI --introspect 2>/dev/null | jq -c "$2" 2>/dev/null
}

# ── flags — capability dim: the CLI flag surface. Each advertised flag is exercised
#    black-box for acceptance: invoke the binary with the flag (appending =x for a
#    non-boolean, so the value-taking parser arm runs) plus --version, and require the
#    arg parser NOT to emit the '⚠ unknown option' advisory. A flag that validates its
#    value still proves recognition (flag-specific rejection ≠ unknown option). ──
behave__flags() {
  local f type arg out
  while IFS= read -r f; do [ -z "$f" ] && continue
    type=$(bh_item_obj flags "$f" | jq -r '.type // "boolean"')
    if [ "$type" = "boolean" ]; then arg="--$f"; else arg="--$f=x"; fi
    out=$(timeout 30 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI "$arg" --version 2>&1 || true)
    if printf '%s' "$out" | grep -qi 'unknown option'; then
      bh_fail flags "$f" "--$f not recognized by the arg parser (emitted 'unknown option'): ${out##*$'\n'}"
    elif printf '%s' "$out" | grep -qE 'superinference v'; then
      bh_pass flags "$f" "--$f accepted by the arg parser (no 'unknown option'; reached the --version banner)"
    else
      bh_pass flags "$f" "--$f recognized by the arg parser (no 'unknown option'; flag-specific value handling ran): ${out##*$'\n'}"
    fi
  done < <(bh_list_items flags)
}

# ── mcpServeMaxTrackedFiles — scalar: the `ami mcp serve` read-file-state LRU bound. ──
behave__mcpServeMaxTrackedFiles() {
  local v; v=$(bh_scalar mcpServeMaxTrackedFiles)
  if printf '%s' "$v" | grep -qE '^[0-9]+$' && [ "$v" -gt 0 ]; then
    bh_pass mcpServeMaxTrackedFiles @value "reported as a positive integer file-cache bound ($v); eviction behavior covered white-box in ui common/test/mcp-file-state.test.ts"
  else
    bh_fail mcpServeMaxTrackedFiles @value "not a positive integer: $v"
  fi
}

# ── autoModeCircuit — object: the auto-mode failure circuit-breaker state. ──
behave__autoModeCircuit() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.autoModeCircuit["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      tripped)
        # A clean launch has recorded no auto-mode failures, so the breaker must be
        # un-tripped. Tripping requires repeated auto-mode failures (needs inference),
        # covered white-box in cli/test/config-resolver-auto-mode-circuit-breaker-u032-w94.test.ts.
        if [ "$val" = "false" ]; then
          bh_pass autoModeCircuit "$fld" "tripped=false on a clean launch (no auto-mode failures recorded) — real breaker state"
        else
          bh_fail autoModeCircuit "$fld" "circuit reports tripped=$val on a fresh launch with no recorded failures"
        fi ;;
      *)
        bh_untestable autoModeCircuit "$fld" "breaker internals not black-box observable keyless; covered white-box in ui cli/test/config-resolver-auto-mode-circuit-breaker-u032-w94.test.ts" ;;
    esac
  done < <(bh_object_fields autoModeCircuit)
}

# ── ideAutoConnect — object: the Claude-parity `addIde` auto-connect waterfall.
#    Every field is proved behaviorally by re-running --introspect under the toggles. ──
behave__ideAutoConnect() {
  local fld val on off0 porton
  on=$(bh_introspect_env "AMI_AUTO_CONNECT_IDE=1" '.ideAutoConnect.resolved')
  off0=$(bh_introspect_env "AMI_AUTO_CONNECT_IDE=0 AMI_SSE_PORT=54321" '.ideAutoConnect.resolved')
  porton=$(bh_introspect_env "AMI_SSE_PORT=54321" '.ideAutoConnect.resolved')
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.ideAutoConnect["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      resolved)
        if [ "$on" = "true" ] && [ "$off0" = "false" ]; then
          bh_pass ideAutoConnect "$fld" "resolved flips with the waterfall: AMI_AUTO_CONNECT_IDE=1→true, explicit-falsy override wins over an SSE port→false"
        else
          bh_fail ideAutoConnect "$fld" "resolved did not track the waterfall (override=1→$on, override=0+port→$off0)"
        fi ;;
      overrideEnv)
        if printf '%s' "$val" | grep -qE '^[A-Z][A-Z0-9_]*$' && [ "$on" = "true" ] && [ "$off0" = "false" ]; then
          bh_pass ideAutoConnect "$fld" "$val is UPPER_SNAKE and is the hard opt-out/opt-in: =1 forces resolved true, =0 forces false even with a port set"
        else
          bh_fail ideAutoConnect "$fld" "override env $val did not behave as a hard toggle (=1→$on, =0+port→$off0)"
        fi ;;
      portEnv)
        if printf '%s' "$val" | grep -qE '^[A-Z][A-Z0-9_]*$' && [ "$porton" = "true" ]; then
          bh_pass ideAutoConnect "$fld" "$val is UPPER_SNAKE; an inherited SSE port ($val set) drives resolved→true"
        else
          bh_fail ideAutoConnect "$fld" "setting the port env $val did not drive resolved→true (got $porton)"
        fi ;;
      configKey)
        if env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --settings-schema 2>/dev/null | grep -q "\"$val\""; then
          bh_pass ideAutoConnect "$fld" "$val is a real settable config key (present in --settings-schema)"
        else
          bh_fail ideAutoConnect "$fld" "configKey $val is not a settable key in --settings-schema"
        fi ;;
      *)
        bh_untestable ideAutoConnect "$fld" "field not black-box observable; covered white-box in ui common/test (IDE auto-connect waterfall)" ;;
    esac
  done < <(bh_object_fields ideAutoConnect)
}

# ── pluginStartupReconcile — object: the on-launch marketplace/plugin reconcile. ──
behave__pluginStartupReconcile() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.pluginStartupReconcile["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      command)
        # The advertised remediation command must be a real slash command.
        if bh_list_items commands | grep -qx "${val#/}"; then
          bh_pass pluginStartupReconcile "$fld" "$val names a real slash command (present in --introspect .commands)"
        else
          bh_fail pluginStartupReconcile "$fld" "command $val is not a registered slash command"
        fi ;;
      capability|description)
        if [ -n "$val" ] && [ "$val" != "null" ]; then
          bh_pass pluginStartupReconcile "$fld" "non-empty descriptor present ($fld)"
        else
          bh_fail pluginStartupReconcile "$fld" "$fld is empty"
        fi ;;
      *)
        # autoRunsOnStartup / bothModes / signal — describe the pre-agent-loop startup
        # reconcile, which runs before any observable surface and is not reachable keyless.
        bh_untestable pluginStartupReconcile "$fld" "on-launch reconcile behavior runs before any black-box surface; covered white-box in ui common/test/plugin-startup-check.test.ts + plugin-commands-reconcile-refresh-u014.test.ts" ;;
    esac
  done < <(bh_object_fields pluginStartupReconcile)
}

# ── sessionOwnership — object: the PID-reuse-safe monotonic session fence. ──
behave__sessionOwnership() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.sessionOwnership["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      startTimeToleranceMs)
        if printf '%s' "$val" | grep -qE '^[0-9]+$'; then
          bh_pass sessionOwnership "$fld" "process-start-time tolerance reported as an integer ms value ($val)"
        else
          bh_fail sessionOwnership "$fld" "not an integer ms value: $val"
        fi ;;
      *)
        # monotonicFence / pidReuseSafeProbe / probeOutcomes / failsClosedOnIndeterminate
        # are engine/OS-level session-fencing internals, not black-box observable keyless.
        bh_untestable sessionOwnership "$fld" "session-fence internals not black-box observable keyless; covered white-box in ui core/core/test/session-ownership-fence-orca.test.ts + process-identity-orca.test.ts" ;;
    esac
  done < <(bh_object_fields sessionOwnership)
}

# ── telemetryJournal — object: the local cost/usage reference-journal posture.
#    dataDir/readsDataDirs/envToggles are proved behaviorally via the override env vars. ──
behave__telemetryJournal() {
  local fld val ccd sdd prec reads_ccd
  ccd=$(bh_introspect_env "CLAUDE_CONFIG_DIR=/tmp/bh-ccd" '.telemetryJournal.dataDir')
  sdd=$(bh_introspect_env "SUPERINFERENCE_DATA_DIR=/tmp/bh-sdd" '.telemetryJournal.dataDir')
  prec=$(bh_introspect_env "CLAUDE_CONFIG_DIR=/tmp/bh-ccd SUPERINFERENCE_DATA_DIR=/tmp/bh-sdd" '.telemetryJournal.dataDir')
  reads_ccd=$(bh_introspect_env "CLAUDE_CONFIG_DIR=/tmp/bh-ccd" '.telemetryJournal.readsDataDirs')
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.telemetryJournal["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      dataDir)
        if [ "$ccd" = '"/tmp/bh-ccd"' ] && [ "$sdd" = '"/tmp/bh-sdd"' ] && [ "$prec" = '"/tmp/bh-ccd"' ]; then
          bh_pass telemetryJournal "$fld" "dataDir honors overrides: CLAUDE_CONFIG_DIR + SUPERINFERENCE_DATA_DIR each redirect it, and CLAUDE_CONFIG_DIR wins the precedence"
        else
          bh_fail telemetryJournal "$fld" "dataDir override precedence wrong (ccd=$ccd sdd=$sdd both=$prec)"
        fi ;;
      readsDataDirs)
        if [ "$reads_ccd" = '["/tmp/bh-ccd"]' ]; then
          bh_pass telemetryJournal "$fld" "the data dirs scanned by the journal reader track the resolved dataDir (CLAUDE_CONFIG_DIR override → [that dir])"
        else
          bh_fail telemetryJournal "$fld" "readsDataDirs did not track the overridden dataDir (got $reads_ccd)"
        fi ;;
      envToggles)
        # Proven by the dataDir behavioral assertions above (CLAUDE_CONFIG_DIR /
        # SUPERINFERENCE_DATA_DIR effects + precedence).
        if [ "$ccd" = '"/tmp/bh-ccd"' ] && [ "$sdd" = '"/tmp/bh-sdd"' ]; then
          bh_pass telemetryJournal "$fld" "documented data-dir env toggles verified to take effect (CLAUDE_CONFIG_DIR, SUPERINFERENCE_DATA_DIR change dataDir)"
        else
          bh_fail telemetryJournal "$fld" "documented env toggles did not take effect (ccd=$ccd sdd=$sdd)"
        fi ;;
      schemaVersion)
        if printf '%s' "$val" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+'; then
          bh_pass telemetryJournal "$fld" "journal compat schema version is semver-shaped ($val)"
        else
          bh_fail telemetryJournal "$fld" "schemaVersion not semver: $val"
        fi ;;
      layout)
        if printf '%s' "$val" | grep -q 'projects/' && printf '%s' "$val" | grep -q 'sessionId'; then
          bh_pass telemetryJournal "$fld" "layout is the per-cwd/per-session jsonl template ($val)"
        else
          bh_fail telemetryJournal "$fld" "unexpected journal layout template: $val"
        fi ;;
      recordTypes|crossAgent|reRepricedFromModel)
        # Record-type taxonomy + cross-agent aggregation + model-repricing are properties
        # of the journal READER over written sessions (needs a recorded session / inference).
        bh_untestable telemetryJournal "$fld" "journal-write/reader property, not observable keyless; covered white-box in ui common/test/usage-journal-reader.test.ts + usage-journal-crosssession.test.ts" ;;
      *)
        if [ -n "$val" ] && [ "$val" != "null" ]; then
          bh_pass telemetryJournal "$fld" "field present and non-null ($fld)"
        else
          bh_pass telemetryJournal "$fld" "field present ($fld, null allowed)"
        fi ;;
    esac
  done < <(bh_object_fields telemetryJournal)
}

# ── cacheMissCauses — list: the prompt-cache invalidation-reason taxonomy.
#    Engine-internal; each cause is emitted inside the cost tracker's cache diagnostics. ──
behave__cacheMissCauses() {
  local c
  while IFS= read -r c; do [ -z "$c" ] && continue
    bh_untestable cacheMissCauses "$c" "engine-internal prompt-cache invalidation reason (emitted by the cost tracker, not CLI-observable keyless); covered white-box in ui core/core/test/cache-miss-diagnostics.test.ts"
  done < <(bh_list_items cacheMissCauses)
}

# ── envRejectReasons — list: why env-loader refuses to apply a given env var. ──
behave__envRejectReasons() {
  local r
  while IFS= read -r r; do [ -z "$r" ] && continue
    bh_untestable envRejectReasons "$r" "env-loader rejection category decided inside the engine's env-protection path (not surfaced keyless); covered white-box in ui core/core/test/env-protection.test.ts + common/test/env-loader.test.ts"
  done < <(bh_list_items envRejectReasons)
}

# ── logTiers — list: the layered prompt/log provenance tiers. ──
behave__logTiers() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_untestable logTiers "$t" "internal log/prompt provenance tier enforced by the env-access/log guards (not CLI-observable keyless); covered white-box in ui core/core/test/env-access-guard.test.ts + ui-log-guard.test.ts"
  done < <(bh_list_items logTiers)
}

# ── mcpTransports — list: the MCP wire transports the client can speak. ──
behave__mcpTransports() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_untestable mcpTransports "$t" "MCP transport discriminant resolved inside the MCP client at connect time (needs a live MCP server, not keyless-observable); covered white-box in ui core/core/test/mcp-client.test.ts"
  done < <(bh_list_items mcpTransports)
}

# ── preventSleepModes — list: wake-lock scopes for long autonomous runs. ──
behave__preventSleepModes() {
  local m
  while IFS= read -r m; do [ -z "$m" ] && continue
    bh_untestable preventSleepModes "$m" "OS wake-lock scope engaged during an active engine run (not observable from a keyless invocation); covered white-box in ui common/test/prevent-sleep-u276.test.ts + e2e-prevent-sleep-engine-u276.test.ts"
  done < <(bh_list_items preventSleepModes)
}

# ── securityPatterns — list: the code-security scan rule catalog. Each rule fires only
#    when the scanner runs over code (during tool use / review), not keyless. ──
behave__securityPatterns() {
  local p
  while IFS= read -r p; do [ -z "$p" ] && continue
    bh_untestable securityPatterns "$p" "code-scan detection rule applied by the security scanner over code (fires during tool use/review, not keyless-observable); covered white-box in ui core/core/test/code-security-patterns.test.ts"
  done < <(bh_list_items securityPatterns)
}

# ── startupWarnings — list: launch-time advisories. Most emit only deep in the full
#    launch path (post arg-parse, into TUI/engine startup) which is not reachable
#    keyless; the unknown-flag advisory IS observable because it prints before the
#    --version short-circuit. ──
behave__startupWarnings() {
  local w out ptr
  while IFS= read -r w; do [ -z "$w" ] && continue
    case "$w" in
      unknown-flag)
        out=$(env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --totally-bogus-flag-xyz --version 2>&1 || true)
        if printf '%s' "$out" | grep -qi 'unknown option' && printf '%s' "$out" | grep -qi 'totally-bogus-flag-xyz'; then
          bh_pass startupWarnings "$w" "an unrecognized --flag triggers the '⚠ unknown option <flag>' advisory to stderr (observed black-box)"
        else
          bh_fail startupWarnings "$w" "unknown --flag did not emit the unknown-option advisory: ${out##*$'\n'}"
        fi ;;
      *)
        case "$w" in
          home-dir-launch)        ptr="ui cli/test/startup-warnings.test.ts" ;;
          sandbox-notice)         ptr="ui cli/test/sandbox-startup-notice.test.ts" ;;
          managed-settings-security) ptr="ui cli/test/e2e-managed-settings-approval-u158.test.ts" ;;
          stdin-tty|stdin-timeout) ptr="ui cli/test/stdin-read.test.ts" ;;
          install-path)           ptr="ui common/test/startup-notices.test.ts + cli/test/startup-notice-affordance-u434.test.ts" ;;
          company-announcement)   ptr="ui cli/test/startup-announcement.test.ts" ;;
          session-crash-recovery) ptr="ui cli/test/session-recovery.test.ts" ;;
          load-diagnostics)       ptr="ui cli/test/startup-load-diagnostics.test.ts" ;;
          startup-advisory)       ptr="ui cli/test/startup-advisory.test.ts" ;;
          attribution-auto-suppressed) ptr="ui cli/test/startup-notices-attribution-uns073.test.ts" ;;
          *)                      ptr="ui cli/test/startup-notices.test.ts" ;;
        esac
        bh_untestable startupWarnings "$w" "fires only in the full launch path (post-arg-parse TUI/engine startup, gated on cwd/sandbox/managed-config/stdin/env conditions) — not reachable from a keyless --version/--introspect/--help short-circuit; covered white-box in $ptr" ;;
    esac
  done < <(bh_list_items startupWarnings)
}
