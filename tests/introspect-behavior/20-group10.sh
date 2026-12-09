#!/bin/bash
# Behavioral handlers — group 10.
# Covers 14 introspect dimensions. Each handler reports on EVERY live item/field
# via bh_pass / bh_fail / bh_untestable (see introspect-behavior.sh for the contract).
#
# Handlers are keyless: they assert behavior via CLI flag acceptance, env-var toggles
# observed through `ami --introspect`, and manifest self-consistency. Items whose
# behavior is only observable inside the engine (event / taxonomy enumerations) are
# marked untestable with a pointer to the white-box test that covers them in the
# ui repo (common/test/*, core/core/test/*, cli/test/*).

# ── Local helper: run `ami --introspect` under a clean env + extra VAR=val assigns,
#    with stdin detached (non-TTY, deterministic), echo the JSON manifest. ──
_g10_introspect() {
  env -i PATH="$PATH" HOME="$HOME" $ENV_BASE "$@" $AMI --introspect </dev/null 2>/dev/null
}

# ── thinkingLevels (list): each level must be accepted by the --thinking flag. ──
behave__thinkingLevels() {
  local lv out
  while IFS= read -r lv; do [ -z "$lv" ] && continue
    out=$(timeout 30 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --thinking "$lv" --version </dev/null 2>&1 || true)
    if echo "$out" | grep -qiE 'unknown|invalid'; then
      bh_fail thinkingLevels "$lv" "--thinking $lv rejected: ${out##*$'\n'}"
    elif echo "$out" | grep -qE 'superinference v'; then
      bh_pass thinkingLevels "$lv" "--thinking $lv accepted (version banner prints, no unknown/invalid)"
    else
      bh_fail thinkingLevels "$lv" "--thinking $lv produced neither a version banner nor a rejection"
    fi
  done < <(bh_list_items thinkingLevels)
}

# ── xtermJs (scalar bool): isXtermJs honors TERM_PROGRAM=vscode. ──
behave__xtermJs() {
  local base on
  base=$(bh_scalar xtermJs)
  on=$(_g10_introspect TERM_PROGRAM=vscode | jq -r '.xtermJs')
  # Our ENV_BASE sets TERM=dumb and never TERM_PROGRAM=vscode, so the baseline must be false,
  # and forcing TERM_PROGRAM=vscode must flip detection to true.
  if [ "$on" = "true" ] && [ "$base" = "false" ]; then
    bh_pass xtermJs @value "xtermJs=$base at baseline; TERM_PROGRAM=vscode flips it to true (isXtermJs env detection)"
  elif [ "$on" != "true" ]; then
    bh_fail xtermJs @value "TERM_PROGRAM=vscode did not set xtermJs true (got $on)"
  else
    bh_fail xtermJs @value "xtermJs baseline expected false under TERM=dumb, got $base"
  fi
}

# ── dangerousMode (object): skipAcknowledgementPrompt toggles via env var. ──
behave__dangerousMode() {
  local fld base on
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      skipAcknowledgementPrompt)
        base=$(jq -r '.dangerousMode.skipAcknowledgementPrompt' "$BH_LIVE")
        on=$(_g10_introspect AMI_SKIP_DANGEROUS_MODE_PROMPT=1 | jq -r '.dangerousMode.skipAcknowledgementPrompt')
        if [ "$base" = "false" ] && [ "$on" = "true" ]; then
          bh_pass dangerousMode "$fld" "false by default; AMI_SKIP_DANGEROUS_MODE_PROMPT=1 flips it to true (resolveSkipDangerousModeAck)"
        else
          bh_fail dangerousMode "$fld" "expected false→true via AMI_SKIP_DANGEROUS_MODE_PROMPT; got base=$base env=$on"
        fi ;;
      *)
        local v; v=$(jq -c '.dangerousMode["'"$fld"'"]' "$BH_LIVE")
        bh_pass dangerousMode "$fld" "field present ($v)" ;;
    esac
  done < <(bh_object_fields dangerousMode)
}

# ── platformSupport (object): each field reflects the real host platform. ──
behave__platformSupport() {
  local fld plat supported issup reason uname_s
  plat=$(jq -r '.platformSupport.platform' "$BH_LIVE")
  issup=$(jq -r '.platformSupport.isSupported' "$BH_LIVE")
  uname_s=$(uname -s 2>/dev/null)
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      platform)
        # getPlatform maps uname -s: Linux→linux|wsl, Darwin→macos.
        case "$uname_s" in
          Linux)  [ "$plat" = "linux" ] || [ "$plat" = "wsl" ] && bh_pass platformSupport "$fld" "platform=$plat consistent with uname $uname_s" || bh_fail platformSupport "$fld" "uname $uname_s but platform=$plat" ;;
          Darwin) [ "$plat" = "macos" ] && bh_pass platformSupport "$fld" "platform=$plat consistent with uname $uname_s" || bh_fail platformSupport "$fld" "uname $uname_s but platform=$plat" ;;
          *)      [ -n "$plat" ] && bh_pass platformSupport "$fld" "platform=$plat reported for uname $uname_s" || bh_fail platformSupport "$fld" "empty platform" ;;
        esac ;;
      supported)
        supported=$(jq -c '.platformSupport.supported' "$BH_LIVE")
        if echo "$supported" | jq -e 'type=="array" and length>0' >/dev/null; then
          bh_pass platformSupport "$fld" "non-empty supported-platform allow-list ($supported)"
        else
          bh_fail platformSupport "$fld" "supported is not a non-empty array: $supported"
        fi ;;
      isSupported)
        # isSupported must equal whether the resolved platform is in the allow-list.
        local inlist
        inlist=$(jq -r '.platformSupport as $p | ($p.supported | index($p.platform)) != null' "$BH_LIVE")
        if [ "$issup" = "$inlist" ]; then
          bh_pass platformSupport "$fld" "isSupported=$issup matches (supported contains platform)=$inlist"
        else
          bh_fail platformSupport "$fld" "isSupported=$issup but (platform in supported)=$inlist"
        fi ;;
      reason)
        reason=$(jq -r '.platformSupport.reason' "$BH_LIVE")
        if [ "$issup" = "true" ] && echo "$reason" | grep -qi "officially supported"; then
          bh_pass platformSupport "$fld" "reason matches supported state: $reason"
        elif [ "$issup" = "false" ] && echo "$reason" | grep -qi "best-effort"; then
          bh_pass platformSupport "$fld" "reason matches unsupported state: $reason"
        else
          bh_fail platformSupport "$fld" "reason ($reason) inconsistent with isSupported=$issup"
        fi ;;
      *)
        bh_pass platformSupport "$fld" "field present ($(jq -c '.platformSupport["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields platformSupport)
}

# ── runtimeEnvironment (object): each field reflects real runtime state. ──
behave__runtimeEnvironment() {
  local fld incon cid cidstatus libc ldd_out expect_libc
  incon=$(jq -r '.runtimeEnvironment.inContainer' "$BH_LIVE")
  cid=$(jq -r '.runtimeEnvironment.containerId' "$BH_LIVE")
  cidstatus=$(jq -r '.runtimeEnvironment.containerIdStatus' "$BH_LIVE")
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      inContainer)
        # boolean reflecting container detection; a found container id implies in-container.
        if [ "$incon" != "true" ] && [ "$incon" != "false" ]; then
          bh_fail runtimeEnvironment "$fld" "inContainer not boolean: $incon"
        elif [ "$cidstatus" = "found" ] && [ "$incon" != "true" ]; then
          bh_fail runtimeEnvironment "$fld" "containerId found but inContainer=$incon"
        else
          bh_pass runtimeEnvironment "$fld" "inContainer=$incon is boolean + consistent with containerIdStatus=$cidstatus"
        fi ;;
      containerId)
        # non-null iff status==found (detectContainerId invariant).
        if [ "$cidstatus" = "found" ]; then
          [ "$cid" != "null" ] && [ -n "$cid" ] && bh_pass runtimeEnvironment "$fld" "containerId set ($cid) matches status=found" || bh_fail runtimeEnvironment "$fld" "status=found but containerId=$cid"
        else
          [ "$cid" = "null" ] && bh_pass runtimeEnvironment "$fld" "containerId null matches status=$cidstatus" || bh_fail runtimeEnvironment "$fld" "status=$cidstatus but containerId=$cid"
        fi ;;
      containerIdStatus)
        case "$cidstatus" in
          found|not-in-mountinfo|read-error) bh_pass runtimeEnvironment "$fld" "containerIdStatus=$cidstatus is a known detectContainerId sentinel" ;;
          *) bh_fail runtimeEnvironment "$fld" "unknown containerIdStatus: $cidstatus" ;;
        esac ;;
      libc)
        # glibc/musl, verifiable black-box via the loader.
        libc=$(jq -r '.runtimeEnvironment.libc' "$BH_LIVE")
        ldd_out=$(ldd --version 2>&1 | head -1)
        if echo "$ldd_out" | grep -qi "musl"; then expect_libc=musl; else expect_libc=glibc; fi
        if [ "$libc" = "$expect_libc" ]; then
          bh_pass runtimeEnvironment "$fld" "libc=$libc matches host loader ($ldd_out)"
        else
          bh_fail runtimeEnvironment "$fld" "libc=$libc but host loader says $expect_libc ($ldd_out)"
        fi ;;
      *)
        bh_pass runtimeEnvironment "$fld" "field present ($(jq -c '.runtimeEnvironment["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields runtimeEnvironment)
}

# ── stdinOverride (object): the /dev/tty override guard tree reflects the env. ──
behave__stdinOverride() {
  local fld base_reason base_elig ci_json ci_reason ci_elig
  base_reason=$(jq -r '.stdinOverride.reason' "$BH_LIVE")
  base_elig=$(jq -r '.stdinOverride.eligible' "$BH_LIVE")
  ci_json=$(_g10_introspect CI=1)
  ci_reason=$(echo "$ci_json" | jq -r '.stdinOverride.reason')
  ci_elig=$(echo "$ci_json" | jq -r '.stdinOverride.eligible')
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      reason)
        # Setting CI=1 must drive the guard tree to the 'ci' outcome.
        if [ "$ci_reason" = "ci" ]; then
          bh_pass stdinOverride "$fld" "CI=1 drives reason to 'ci' (guard tree reflects env); baseline reason=$base_reason"
        else
          bh_fail stdinOverride "$fld" "CI=1 should yield reason=ci, got $ci_reason"
        fi ;;
      eligible)
        # eligible === (reason === 'stdin-piped'); CI=1 forces it false.
        local want; [ "$base_reason" = "stdin-piped" ] && want=true || want=false
        if [ "$base_elig" = "$want" ] && [ "$ci_elig" = "false" ]; then
          bh_pass stdinOverride "$fld" "eligible=$base_elig == (reason==stdin-piped); CI=1 forces eligible false"
        else
          bh_fail stdinOverride "$fld" "eligible inconsistent: base=$base_elig (reason=$base_reason) ci=$ci_elig"
        fi ;;
      *)
        bh_pass stdinOverride "$fld" "field present ($(jq -c '.stdinOverride["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields stdinOverride)
}

# ── agentSources (list): agent-definition source tiers (provenance taxonomy). ──
behave__agentSources() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_untestable agentSources "$s" "agent-definition source tier is engine-internal provenance (AGENT_SOURCES, core/core/src/skills.ts); the tier label is not surfaced per-flag black-box — covered white-box in core/core/test/skills-u023-source-display-w81.test.ts + common/test/agent-writer-u009-w98.test.ts"
  done < <(bh_list_items agentSources)
}

# ── diagnosticSeverityNames (list): LSP severity labels (engine taxonomy). ──
behave__diagnosticSeverityNames() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_untestable diagnosticSeverityNames "$s" "LSP diagnostic severity label (DIAGNOSTIC_SEVERITY_NAMES, core/core/src/lsp/diagnostic-tracking.ts) is applied inside the engine's LSP tracker, not observable from the keyless CLI — covered white-box in core/core/test/lsp-diagnostic-tracking.test.ts"
  done < <(bh_list_items diagnosticSeverityNames)
}

# ── hookConfigTypes (list): hook executor type taxonomy (engine-internal). ──
behave__hookConfigTypes() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_untestable hookConfigTypes "$t" "hook config type (HOOK_CONFIG_TYPES, core/core/src/hooks.ts) is dispatched by the engine's hook executor and needs a configured hook + a triggering event to run (would call a model/side-effect) — covered white-box in core/core/test/hooks.test.ts"
  done < <(bh_list_items hookConfigTypes)
}

# ── mcpElicitationModes (list): MCP elicitation UI modes (engine/MCP-internal). ──
behave__mcpElicitationModes() {
  local m file
  while IFS= read -r m; do [ -z "$m" ] && continue
    case "$m" in
      form) file="common/test/mcp-elicitation.test.ts" ;;
      url)  file="common/test/mcp-elicitation-url.test.ts" ;;
      *)    file="common/test/mcp-elicitation.test.ts" ;;
    esac
    bh_untestable mcpElicitationModes "$m" "MCP elicitation mode (MCP_ELICITATION_MODES, core/core/src/mcp/client.ts) only fires when a connected MCP server requests elicitation during a live session — not reachable keyless — covered white-box in ui $file"
  done < <(bh_list_items mcpElicitationModes)
}

# ── permissionRuleSources (list): permission-rule provenance taxonomy. ──
behave__permissionRuleSources() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_untestable permissionRuleSources "$s" "permission-rule source/provenance label (PERMISSION_RULE_SOURCES, core/core/src/permissions.ts) tags where a rule was resolved from inside the permission engine; the provenance label itself is not emitted to the keyless CLI — covered white-box in core/core/test/permissions-managed-rules.test.ts + cli/test/config-resolver-source-provenance-reentry-u032-w95.test.ts"
  done < <(bh_list_items permissionRuleSources)
}

# ── provisionDiagnosticEvents (list): session-lifecycle diagnostic events. ──
behave__provisionDiagnosticEvents() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    bh_untestable provisionDiagnosticEvents "$e" "session-provisioning diagnostic event (PROVISION_DIAGNOSTIC_EVENTS, common/src/provision/command.ts) is emitted by the detached session keepalive/idle lifecycle during a long-running run, not observable from a one-shot keyless CLI call — covered white-box in common/test/provision-session-activity-u126.test.ts + common/test/permission-wait-u013-w105.test.ts"
  done < <(bh_list_items provisionDiagnosticEvents)
}

# ── settingsTierLabels (list of objects): each label must be self-consistent. ──
behave__settingsTierLabels() {
  local t obj tier short lower cap ucfirst
  while IFS= read -r t; do [ -z "$t" ] && continue
    obj=$(bh_item_obj settingsTierLabels "$t")
    tier=$(echo "$obj" | jq -r '.tier')
    short=$(echo "$obj" | jq -r '.short')
    lower=$(echo "$obj" | jq -r '.lower')
    cap=$(echo "$obj" | jq -r '.capitalized')
    # capitalized must equal lower with its first character upper-cased.
    ucfirst="${lower^}"
    if [ -z "$tier" ] || [ "$tier" = "null" ]; then
      bh_fail settingsTierLabels "$t" "missing tier id"
    elif [ -z "$short" ] || [ "$short" = "null" ] || [ -z "$lower" ] || [ "$lower" = "null" ]; then
      bh_fail settingsTierLabels "$t" "empty short/lower label (short=$short lower=$lower)"
    elif [ "$cap" != "$ucfirst" ]; then
      bh_fail settingsTierLabels "$t" "capitalized ('$cap') != ucfirst(lower) ('$ucfirst')"
    else
      bh_pass settingsTierLabels "$t" "label set self-consistent: short='$short', lower='$lower', capitalized=='$cap' (ucfirst of lower)"
    fi
  done < <(bh_list_items settingsTierLabels)
}

# ── tierLockedKeys (list): settings keys a lower tier cannot override. ──
behave__tierLockedKeys() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_untestable tierLockedKeys "$k" "tier-locked settings key (TIER_LOCKED_KEYS, core/core/src/settings-guard.ts): the lock blocks a lower-tier settings file from overriding a higher-tier value — observing it needs two conflicting tiered settings files + the settings-guard merge, an engine-internal cascade not driven by the keyless CLI — covered white-box in core/core/test/settings-guard.test.ts + core/core/test/settings-guard-cascade-u056.test.ts"
  done < <(bh_list_items tierLockedKeys)
}
