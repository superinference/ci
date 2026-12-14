#!/bin/bash
# Behavioral handlers — group 03.
# Dimensions: skills messageIdleNotifThresholdMs autonomySafetyBreakers
#   launchConfigKnobs preventSleepEnv settingsSchema toolSearch codeLoadingPrefixes
#   errorCategories lspServers modelAliases processEnvDefaults sensitiveEnvVars subcommands
#
# Each behave__<dim> reports on EVERY live item/field of its dimension via
# bh_pass / bh_fail / bh_delegated (contract in ../introspect-behavior.sh).
# Handlers iterate live items with the framework helpers — never a hardcoded list.

# ── local helpers (keyless: --introspect / flag-acceptance / env toggles) ──
# Run `ami --introspect` with extra KEY=VAL env assignments; echo JSON (or nothing).
_g3_intro() { timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE "$@" $AMI --introspect 2>/dev/null; }
# Run `ami <args…>` (flags/subcommands after the binary); echo combined output.
_g3_ami()   { timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI "$@" 2>&1; }
# True when $1 is a base-10 integer.
_g3_isint() { [[ "$1" =~ ^-?[0-9]+$ ]]; }

# ── KIND: capability list — each skill is executably tested per-item by skills.sh. ──
behave__skills() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    if _g3_ami --introspect >/dev/null 2>&1 && jq -e --arg n "$s" \
         '.skills | map(.name) | index($n) != null' "$BH_LIVE" >/dev/null 2>&1; then
      bh_pass skills "$s" "present in --introspect; executably tested per-item by skills.sh"
    else
      bh_fail skills "$s" "skill advertised but not resolvable in manifest"
    fi
  done < <(bh_list_items skills)
}

# ── KIND: scalar — integer-millisecond shape AND env round-trip: the env var named
#            by messageIdleNotifThresholdEnv must drive the surfaced value. ──
behave__messageIdleNotifThresholdMs() {
  local v ev got; v=$(bh_scalar messageIdleNotifThresholdMs)
  if ! { _g3_isint "$v" && [ "$v" -gt 0 ]; }; then
    bh_fail messageIdleNotifThresholdMs @value "not a positive integer ms: $v"
    return
  fi
  ev=$(bh_scalar messageIdleNotifThresholdEnv)
  got=$(_g3_intro "$ev=12345" | jq -r '.messageIdleNotifThresholdMs' 2>/dev/null)
  if [ "$got" = "12345" ]; then
    bh_pass messageIdleNotifThresholdMs @value "positive integer (${v}ms); $ev=12345 round-trips to .messageIdleNotifThresholdMs=12345"
  else
    bh_fail messageIdleNotifThresholdMs @value "$ev=12345 did not set threshold (got $got)"
  fi
}

# ── KIND: object — assert each breaker's config is internally consistent. ──
# Runtime breaker behavior (crash-loop / process-growth pauses) is engine-internal;
# covered white-box in ui core/core/test/respawn-throttle.test.ts,
# core/core/test/process-growth.test.ts, common/test/tool-guardrails-autonomy-breakers.test.ts.
behave__autonomySafetyBreakers() {
  local fld maxa win rr levels pst
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      respawnThrottle)
        maxa=$(jq -r '.autonomySafetyBreakers.respawnThrottle.maxAttemptsPerWindow' "$BH_LIVE")
        win=$(jq -r  '.autonomySafetyBreakers.respawnThrottle.windowMs' "$BH_LIVE")
        rr=$(jq -r   '.autonomySafetyBreakers.respawnThrottle.refusalReason' "$BH_LIVE")
        if _g3_isint "$maxa" && [ "$maxa" -gt 0 ] && _g3_isint "$win" && [ "$win" -gt 0 ] && [ -n "$rr" ] && [ "$rr" != "null" ]; then
          bh_pass autonomySafetyBreakers "$fld" "coherent throttle: ${maxa} attempts / ${win}ms, refusalReason=$rr"
        else
          bh_fail autonomySafetyBreakers "$fld" "incoherent throttle config (maxAttempts=$maxa windowMs=$win reason=$rr)"
        fi ;;
      processGrowthBreaker)
        levels=$(jq -c '.autonomySafetyBreakers.processGrowthBreaker.levels' "$BH_LIVE")
        pst=$(jq -c    '.autonomySafetyBreakers.processGrowthBreaker.pausesSpawnTools' "$BH_LIVE")
        if echo "$levels" | jq -e 'index("ok") != null and index("critical") != null' >/dev/null 2>&1 \
           && echo "$pst" | jq -e 'length > 0' >/dev/null 2>&1; then
          bh_pass autonomySafetyBreakers "$fld" "levels include ok/critical ($levels); pauses spawn tools $pst"
        else
          bh_fail autonomySafetyBreakers "$fld" "growth breaker missing ok/critical levels or paused tools (levels=$levels tools=$pst)"
        fi ;;
      *)
        if [ "$(jq -c '.autonomySafetyBreakers["'"$fld"'"]' "$BH_LIVE")" != "null" ]; then
          bh_pass autonomySafetyBreakers "$fld" "breaker config present; runtime behavior covered white-box (ui core/core/test/respawn-throttle.test.ts)"
        else
          bh_fail autonomySafetyBreakers "$fld" "breaker field missing"
        fi ;;
    esac
  done < <(bh_object_fields autonomySafetyBreakers)
}

# ── KIND: object — each launch knob is driven by its env var; prove the toggle
#            changes the value surfaced in --introspect. ──
behave__launchConfigKnobs() {
  local fld ev got
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      idleReturn)
        ev=$(jq -r '.launchConfigKnobs.idleReturn.envVars.minutes' "$BH_LIVE")
        got=$(_g3_intro "$ev=42" | jq -r '.launchConfigKnobs.idleReturn.thresholds.minutes' 2>/dev/null)
        if [ "$got" = "42" ]; then
          bh_pass launchConfigKnobs "$fld" "$ev=42 sets idleReturn.thresholds.minutes=42"
        else
          bh_fail launchConfigKnobs "$fld" "$ev did not set minute threshold (got $got)"
        fi ;;
      planAgents)
        ev=$(jq -r '.launchConfigKnobs.planAgents.envVars.count' "$BH_LIVE")
        got=$(_g3_intro "$ev=7" | jq -r '.launchConfigKnobs.planAgents.count' 2>/dev/null)
        if [ "$got" = "7" ]; then
          bh_pass launchConfigKnobs "$fld" "$ev=7 sets planAgents.count=7"
        else
          bh_fail launchConfigKnobs "$fld" "$ev did not set plan agent count (got $got)"
        fi ;;
      promptSuggestion)
        ev=$(jq -r '.launchConfigKnobs.promptSuggestion.envVar' "$BH_LIVE")
        got=$(_g3_intro "$ev=false" | jq -r '.launchConfigKnobs.promptSuggestion.enabled' 2>/dev/null)
        if [ "$got" = "false" ]; then
          bh_pass launchConfigKnobs "$fld" "$ev=false disables promptSuggestion.enabled"
        else
          bh_fail launchConfigKnobs "$fld" "$ev=false did not disable promptSuggestion (enabled=$got)"
        fi ;;
      autoModeDuringPlan)
        ev=$(jq -r '.launchConfigKnobs.autoModeDuringPlan.envVar' "$BH_LIVE")
        got=$(_g3_intro "$ev=true" | jq -r '.launchConfigKnobs.autoModeDuringPlan.enabled' 2>/dev/null)
        if [ "$got" = "true" ]; then
          bh_pass launchConfigKnobs "$fld" "$ev=true enables autoModeDuringPlan.enabled"
        else
          bh_fail launchConfigKnobs "$fld" "$ev=true did not enable autoModeDuringPlan (enabled=$got)"
        fi ;;
      *)
        ev=$(jq -r '.launchConfigKnobs["'"$fld"'"].envVar // (.launchConfigKnobs["'"$fld"'"].envVars|to_entries[0].value) // empty' "$BH_LIVE")
        if [ -n "$ev" ] && [[ "$ev" =~ ^[A-Z][A-Z0-9_]+$ ]]; then
          bh_pass launchConfigKnobs "$fld" "advertises env var $ev (UPPER_SNAKE); specific toggle not yet modeled for this new knob"
        else
          bh_fail launchConfigKnobs "$fld" "knob has no well-formed env var to drive it"
        fi ;;
    esac
  done < <(bh_object_fields launchConfigKnobs)
}

# ── KIND: object — each field maps to an AMI_* env var that drives a field of the
#            resolved .preventSleep state; prove the env toggle round-trips into
#            --introspect (not just that the name is UPPER_SNAKE). ──
behave__preventSleepEnv() {
  local fld val got
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.preventSleepEnv["'"$fld"'"]' "$BH_LIVE")
    if ! [[ "$val" =~ ^AMI_[A-Z0-9_]+$ ]]; then
      bh_fail preventSleepEnv "$fld" "field does not map to a well-formed AMI_ env var: $val"
      continue
    fi
    case "$fld" in
      disable)
        got=$(_g3_intro "$val=false" | jq -r '.preventSleep.enabled' 2>/dev/null)
        if [ "$got" = "false" ]; then
          bh_pass preventSleepEnv "$fld" "$val=false disables prevent-sleep (.preventSleep.enabled=false)"
        else
          bh_fail preventSleepEnv "$fld" "$val=false did not disable prevent-sleep (enabled=$got)"
        fi ;;
      timeoutSeconds)
        got=$(_g3_intro "$val=999" | jq -r '.preventSleep.timeoutSeconds' 2>/dev/null)
        if [ "$got" = "999" ]; then
          bh_pass preventSleepEnv "$fld" "$val=999 sets .preventSleep.timeoutSeconds=999"
        else
          bh_fail preventSleepEnv "$fld" "$val=999 did not set timeoutSeconds (got $got)"
        fi ;;
      restartIntervalMs)
        got=$(_g3_intro "$val=123" | jq -r '.preventSleep.restartIntervalMs' 2>/dev/null)
        if [ "$got" = "123" ]; then
          bh_pass preventSleepEnv "$fld" "$val=123 sets .preventSleep.restartIntervalMs=123"
        else
          bh_fail preventSleepEnv "$fld" "$val=123 did not set restartIntervalMs (got $got)"
        fi ;;
      mode)
        got=$(_g3_intro "$val=system" | jq -r '.preventSleep.mode' 2>/dev/null)
        if [ "$got" = "system" ]; then
          bh_pass preventSleepEnv "$fld" "$val=system sets .preventSleep.mode=system"
        else
          bh_fail preventSleepEnv "$fld" "$val=system did not set mode (got $got)"
        fi ;;
      *)
        got=$(_g3_intro "$val=1" | jq -e '.preventSleep' 2>/dev/null)
        if [ -n "$got" ]; then
          bh_pass preventSleepEnv "$fld" "maps to env var $val (AMI_ UPPER_SNAKE); specific toggle not yet modeled for this new field"
        else
          bh_fail preventSleepEnv "$fld" "setting $val broke --introspect"
        fi ;;
    esac
  done < <(bh_object_fields preventSleepEnv)
}

# ── KIND: object — governed-policy JSON Schema; assert each top-level field is a
#            self-consistent draft-07 schema. ──
behave__settingsSchema() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.settingsSchema["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      '$schema')
        if echo "$val" | grep -qi 'json-schema.org' && echo "$val" | grep -qi 'draft-07'; then
          bh_pass settingsSchema "$fld" "declares draft-07 JSON Schema ($val)"
        else
          bh_fail settingsSchema "$fld" "\$schema is not draft-07: $val"
        fi ;;
      type)
        if [ "$val" = "object" ]; then bh_pass settingsSchema "$fld" "root type is object";
        else bh_fail settingsSchema "$fld" "root type is not object: $val"; fi ;;
      title)
        if [ -n "$val" ] && [ "$val" != "null" ]; then bh_pass settingsSchema "$fld" "non-empty title ($val)";
        else bh_fail settingsSchema "$fld" "empty title"; fi ;;
      properties)
        if jq -e '.settingsSchema.properties | type == "object" and (keys|length > 0)' "$BH_LIVE" >/dev/null 2>&1; then
          bh_pass settingsSchema "$fld" "non-empty properties map ($(jq -r '.settingsSchema.properties|keys|length' "$BH_LIVE") keys)"
        else
          bh_fail settingsSchema "$fld" "properties is not a non-empty object"
        fi ;;
      additionalProperties)
        if [ "$val" = "true" ] || [ "$val" = "false" ]; then
          bh_pass settingsSchema "$fld" "additionalProperties is boolean ($val)"
        else
          bh_fail settingsSchema "$fld" "additionalProperties not boolean: $val"
        fi ;;
      *)
        if [ "$(jq -c '.settingsSchema["'"$fld"'"]' "$BH_LIVE")" != "null" ]; then
          bh_pass settingsSchema "$fld" "schema field present ($val)"
        else
          bh_fail settingsSchema "$fld" "schema field missing"
        fi ;;
    esac
  done < <(bh_object_fields settingsSchema)
}

# ── KIND: object — tool-search config; prove the env knobs actually change the
#            resolved deferral surfaced in --introspect. ──
behave__toolSearch() {
  local fld ev got mode modes
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      env)
        ev=$(jq -r '.toolSearch.env' "$BH_LIVE")
        got=$(_g3_intro "$ev=false" | jq -r '.toolSearch.resolved.resolution.defer' 2>/dev/null)
        if [ "$got" = "false" ]; then
          bh_pass toolSearch "$fld" "$ev=false forces deferral OFF (resolved.resolution.defer=false)"
        else
          bh_fail toolSearch "$fld" "$ev=false did not turn deferral off (defer=$got)"
        fi ;;
      killSwitchEnv)
        ev=$(jq -r '.toolSearch.killSwitchEnv' "$BH_LIVE")
        got=$(_g3_intro "$ev=1" | jq -r '.toolSearch.resolved.resolution.defer' 2>/dev/null)
        if [ "$got" = "false" ]; then
          bh_pass toolSearch "$fld" "$ev=1 kill switch disables experimental deferral (defer=false)"
        else
          bh_fail toolSearch "$fld" "$ev=1 did not disable deferral (defer=$got)"
        fi ;;
      deferUntrustedMcpEnv)
        ev=$(jq -r '.toolSearch.deferUntrustedMcpEnv' "$BH_LIVE")
        got=$(_g3_intro "$ev=true" | jq -r '.toolSearch.resolved.deferUntrustedMcp' 2>/dev/null)
        if [ "$got" = "true" ]; then
          bh_pass toolSearch "$fld" "$ev=true enables deferUntrustedMcp in resolved state"
        else
          bh_fail toolSearch "$fld" "$ev=true did not enable deferUntrustedMcp (got $got)"
        fi ;;
      defaultAutoPercentage)
        ev=$(jq -r '.toolSearch.env' "$BH_LIVE")
        got=$(_g3_intro "$ev=auto:25" | jq -r '.toolSearch.resolved.resolution.percentage' 2>/dev/null)
        if _g3_isint "$(bh_scalar_path '.toolSearch.defaultAutoPercentage')" && [ "$got" = "25" ]; then
          bh_pass toolSearch "$fld" "integer default; auto:N override honored ($ev=auto:25 -> percentage=25)"
        else
          bh_fail toolSearch "$fld" "auto percentage knob not honored (percentage=$got)"
        fi ;;
      modes)
        ev=$(jq -r '.toolSearch.env' "$BH_LIVE")
        local m_off m_on m_auto
        m_off=$(_g3_intro "$ev=false"   | jq -r '.toolSearch.resolved.resolution.mode' 2>/dev/null)
        m_on=$(_g3_intro "$ev=true"     | jq -r '.toolSearch.resolved.resolution.mode' 2>/dev/null)
        m_auto=$(_g3_intro "$ev=auto:10"| jq -r '.toolSearch.resolved.resolution.mode' 2>/dev/null)
        modes=$(jq -c '.toolSearch.modes' "$BH_LIVE")
        if echo "$modes" | jq -e --arg a "$m_off" --arg b "$m_on" --arg c "$m_auto" \
             '(index($a) != null) and (index($b) != null) and (index($c) != null)' >/dev/null 2>&1; then
          bh_pass toolSearch "$fld" "all advertised modes reachable (off->$m_off, on->$m_on, auto->$m_auto)"
        else
          bh_fail toolSearch "$fld" "resolved modes not all in advertised set $modes (off=$m_off on=$m_on auto=$m_auto)"
        fi ;;
      resolved)
        mode=$(jq -r '.toolSearch.resolved.resolution.mode' "$BH_LIVE")
        if jq -e --arg m "$mode" '.toolSearch.modes | index($m) != null' "$BH_LIVE" >/dev/null 2>&1 \
           && _g3_isint "$(jq -r '.toolSearch.resolved.resolution.percentage' "$BH_LIVE")"; then
          bh_pass toolSearch "$fld" "resolved.resolution.mode ($mode) is an advertised mode with a numeric percentage"
        else
          bh_fail toolSearch "$fld" "resolved state inconsistent (mode=$mode not in modes, or non-numeric percentage)"
        fi ;;
      *)
        if [ "$(jq -c '.toolSearch["'"$fld"'"]' "$BH_LIVE")" != "null" ]; then
          bh_pass toolSearch "$fld" "field present ($(jq -c '.toolSearch["'"$fld"'"]' "$BH_LIVE"))"
        else
          bh_fail toolSearch "$fld" "field missing"
        fi ;;
    esac
  done < <(bh_object_fields toolSearch)
}
# tiny path reader used above
bh_scalar_path() { jq -r "$1" "$BH_LIVE"; }

# ── KIND: engine-internal — dangerous code-loading env prefixes stripped/blocked
#            inside the bash sandbox at tool-exec time (requires a model-driven bash
#            call; not keyless-observable). Covered white-box in ui. ──
behave__codeLoadingPrefixes() {
  local p
  while IFS= read -r p; do [ -z "$p" ] && continue
    bh_delegated codeLoadingPrefixes "$p" "env-prefix blocking happens in the bash sandbox during tool execution (not observable keyless via CLI); covered white-box in ui core/core/test/bash-code-loading-vars.test.ts + env-protection.test.ts"
  done < <(bh_list_items codeLoadingPrefixes)
}

# ── KIND: engine-internal — provider-error classification taxonomy used by the
#            retry/backoff logic; only surfaces on real provider failures (needs key +
#            induced errors). Covered white-box in ui. ──
behave__errorCategories() {
  local c
  while IFS= read -r c; do [ -z "$c" ] && continue
    bh_delegated errorCategories "$c" "engine error-classification taxonomy exercised only on live provider failures (needs key + induced error, not keyless); covered white-box in ui common/test/frito-audit-engine.test.ts + w3d-engine-frito-cov.test.ts"
  done < <(bh_list_items errorCategories)
}

# ── KIND: engine-internal — LSP language integrations for plugins; no keyless CLI
#            surface. Covered white-box in ui. ──
behave__lspServers() {
  local l
  while IFS= read -r l; do [ -z "$l" ] && continue
    bh_delegated lspServers "$l" "LSP-server language support has no black-box CLI surface (exercised via plugin LSP wiring); covered white-box in ui core/core/test/plugins-u029-lsp-validation.test.ts + common/test/plugin-installer-lsp-manifest.test.ts"
  done < <(bh_list_items lspServers)
}

# ── KIND: registry mapping — each alias resolves to a concrete model id in the
#            model registry. `--model <alias> --version` only prints the version
#            banner (the banner is emitted before any model resolution), so a printed
#            banner is NOT behavioral acceptance of the alias — it proves nothing about
#            whether the alias resolves. The alias→id mapping is exercised white-box. ──
behave__modelAliases() {
  local a
  while IFS= read -r a; do [ -z "$a" ] && continue
    bh_delegated modelAliases "$a" "alias→model-id resolution is a registry mapping with no keyless black-box surface (the --version banner prints before model resolution, so it is not behavioral acceptance); covered white-box in ui core/core/test/model-registry-aliases.test.ts"
  done < <(bh_list_items modelAliases)
}

# ── KIND: engine-internal — env defaults AMI injects into spawned child processes;
#            observable only by spawning a child that echoes its env (model-driven
#            bash, not keyless). Covered white-box in ui cli/test. ──
behave__processEnvDefaults() {
  local n
  while IFS= read -r n; do [ -z "$n" ] && continue
    bh_delegated processEnvDefaults "$n" "child-process env default is applied to spawned processes only (observable solely via a model-driven bash child, not keyless); covered white-box in ui cli/test/process-env-defaults.test.ts + cli/test/u019-introspect.test.ts"
  done < <(bh_list_items processEnvDefaults)
}

# ── KIND: engine-internal — sensitive env-var name patterns redacted in
#            logging/display; redaction is not surfaced via introspect/help keyless.
#            Covered white-box in ui. ──
behave__sensitiveEnvVars() {
  local v
  while IFS= read -r v; do [ -z "$v" ] && continue
    bh_delegated sensitiveEnvVars "$v" "secret-name redaction happens in log/display paths (not surfaced keyless via CLI/introspect); covered white-box in ui core/core/test/env-access-guard.test.ts + core/core/test/credential-guard-parity-c.test.ts"
  done < <(bh_list_items sensitiveEnvVars)
}

# ── KIND: drivable enumeration — each subcommand must be a recognized dispatch
#            target. Safe-to-invoke ones are actually run; the rest are asserted
#            documented (advertised) in --help. ──
behave__subcommands() {
  local name out help
  help=$(_g3_ami --help)
  while IFS= read -r name; do [ -z "$name" ] && continue
    case "$name" in
      plugin)
        out=$(_g3_ami plugin)
        if echo "$out" | grep -qi 'plugin'; then bh_pass subcommands "$name" "'ami plugin' dispatches to the plugin manager";
        else bh_fail subcommands "$name" "'ami plugin' not recognized"; fi ;;
      "mcp serve")
        # Send a real initialize request and require the server's reply. The release
        # binary takes several seconds to start, so allow 60 s; the server exits when
        # stdin closes after the request.
        out=$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"ci","version":"1"}}}' \
          | timeout 60 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI mcp serve 2>/dev/null || true)
        if echo "$out" | jq -e 'select(.id == 1) | .result.serverInfo.name == "ami"' >/dev/null 2>&1; then
          bh_pass subcommands "$name" "'ami mcp serve' answers an MCP initialize request over stdio (serverInfo.name ami)";
        else bh_fail subcommands "$name" "'ami mcp serve' did not answer initialize (out: ${out:0:120})"; fi ;;
      "auth status")
        out=$(_g3_ami auth status --json | sed '/^ami: process exited/d')
        if echo "$out" | jq -e 'has("loggedIn")' >/dev/null 2>&1; then bh_pass subcommands "$name" "'ami auth status --json' reports resolved auth state";
        else bh_fail subcommands "$name" "'ami auth status --json' did not emit auth JSON"; fi ;;
      "auth approve")
        out=$(_g3_ami auth approve)
        if echo "$out" | grep -qiE 'api key'; then bh_pass subcommands "$name" "'ami auth approve' handled (acts on env-detected API key)";
        else bh_fail subcommands "$name" "'ami auth approve' not recognized (out: ${out:0:80})"; fi ;;
      "auth reject")
        out=$(_g3_ami auth reject)
        if echo "$out" | grep -qiE 'api key'; then bh_pass subcommands "$name" "'ami auth reject' handled (acts on env-detected API key)";
        else bh_fail subcommands "$name" "'ami auth reject' not recognized (out: ${out:0:80})"; fi ;;
      doctor)
        out=$(_g3_ami doctor --json)
        if echo "$out" | jq -e 'type=="object"' >/dev/null 2>&1; then bh_pass subcommands "$name" "'ami doctor --json' emits a diagnostic report";
        else bh_fail subcommands "$name" "'ami doctor --json' did not emit JSON"; fi ;;
      *)
        # update/install (side-effecting) and ps/logs/attach/kill (launcher-level):
        # assert the subcommand is advertised as a dispatch target in --help.
        local first; first=${name%% *}
        if echo "$help" | grep -qiw "$first"; then
          bh_pass subcommands "$name" "documented dispatch target in --help ('$first …')"
        else
          bh_fail subcommands "$name" "subcommand '$name' not documented in --help"
        fi ;;
    esac
  done < <(bh_list_items subcommands)
}
