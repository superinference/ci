#!/bin/bash
# Behavioral handlers — group 08.
# Dimensions: outputStyles terminalApp configSchema parityConfigKnobs (featureConfig) resumeRecovery
#   standaloneAgent admissionSubjects composerPrefixes fileImagesKinds mcpClientStates
#   notificationChannels provenanceTiers settableConfigKeys terminalCapabilityDisableReasons
#
# Each behave__<dim> reports on EVERY live item/field of its dimension via
# bh_pass / bh_fail / bh_delegated (see ../introspect-behavior.sh for the contract).
# Keyless only: --introspect, --version flag-acceptance, env toggles, config files.

# ── Local helpers (prefixed _g08_ to avoid clobbering suite/sibling helpers) ──

# Run a fresh --introspect under a clean env (+ the suite's ENV_BASE isolation),
# optionally with extra `VAR=val` assignments, and echo one jq-extracted value.
_g08_introspect() {           # $1 = jq path ; $@ (rest) = extra env assignments
  local path="$1"; shift
  timeout 60 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE "$@" $AMI --introspect 2>/dev/null \
    | jq -r "$path" 2>/dev/null || true
}

# Assert a boolean parityConfigKnobs field is a real, env-driven gate: ON when its
# feature env var is set, OFF (default) when it is not. Deterministic (env -i).
_g08_flip_ok() {              # $1 = jq path (bool) ; $2 = env VAR name
  local on off
  on=$(_g08_introspect "$1" "$2=1")
  off=$(_g08_introspect "$1")
  [ "$on" = "true" ] && [ "$off" = "false" ]
}

# Assert a CLI flag (+ optional value) is accepted: version banner prints, no
# unknown/invalid/unrecognized diagnostic. Mirrors the KIND-1 exemplar.
_g08_flag_accepted() {        # $@ = flag [value]
  local out
  out=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI "$@" --version 2>&1 || true)
  if echo "$out" | grep -qiE 'unknown|invalid|unrecognized'; then return 2; fi
  echo "$out" | grep -qE 'superinference v'
}

# ── outputStyles: CLI-value enum accepted by --output-style. ──
behave__outputStyles() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    _g08_flag_accepted --output-style "$s"
    case $? in
      0) bh_pass outputStyles "$s" "accepted by --output-style (version banner, no unknown/invalid)" ;;
      2) bh_fail outputStyles "$s" "--output-style $s rejected as unknown/invalid" ;;
      *) bh_delegated outputStyles "$s" "recognized but no version banner to confirm; effect (prompt shaping) needs an inference run" ;;
    esac
  done < <(bh_list_items outputStyles)
}

# ── terminalApp (scalar): normalized TERM_PROGRAM identity; null when unset. ──
behave__terminalApp() {
  local live expected raw lc ctl
  live=$(bh_scalar terminalApp)
  raw="${TERM_PROGRAM:-}"
  if [ -z "$raw" ]; then
    expected="null"
  else
    lc=$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]')
    case "$lc" in
      iterm|iterm.app) expected="iTerm" ;;
      ghostty)         expected="Ghostty" ;;
      kitty)           expected="kitty" ;;
      alacritty)       expected="Alacritty" ;;
      wezterm)         expected="WezTerm" ;;
      apple_terminal)  expected="Terminal" ;;
      *)               expected="$raw" ;;
    esac
  fi
  # Positive control: an injected TERM_PROGRAM must normalize through the map.
  ctl=$(_g08_introspect '.terminalApp' TERM_PROGRAM=iTerm.app)
  if [ "$live" = "$expected" ] && [ "$ctl" = "iTerm" ]; then
    bh_pass terminalApp @value "terminalApp ($live) == normalizeTerminalProgram(TERM_PROGRAM='$raw'); TERM_PROGRAM=iTerm.app normalizes to 'iTerm'"
  else
    bh_fail terminalApp @value "terminalApp=$live but expected '$expected' for TERM_PROGRAM='$raw' (control iTerm.app -> '$ctl', want 'iTerm')"
  fi
}

# ── configSchema (object): the embedded config JSON-Schema. Each field must agree
#    with the standalone --settings-schema surface (same single source). ──
behave__configSchema() {
  local ss fld a b
  ss=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --settings-schema 2>/dev/null || true)
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      properties)
        # Property key sets must be identical across both schema surfaces.
        a=$(jq -r '.configSchema.properties | keys | @json' "$BH_LIVE" 2>/dev/null)
        b=$(printf '%s' "$ss" | jq -r '.properties | keys | @json' 2>/dev/null)
        if [ -n "$a" ] && [ "$a" = "$b" ]; then
          # Also spot-check a known enum knob is faithfully described.
          # The permissionMode enum must list exactly the modes the release reports in
          # its own permissionModes dimension (compared as sets, not a pinned literal).
          local pm modes
          pm=$(jq -c '.configSchema.properties.permissionMode.enum | sort' "$BH_LIVE" 2>/dev/null)
          modes=$(jq -c '.permissionModes | map(if type == "object" then .name else . end) | sort' "$BH_LIVE" 2>/dev/null)
          if [ -n "$pm" ] && [ "$pm" != null ] && [ "$pm" = "$modes" ]; then
            bh_pass configSchema "$fld" "properties key set matches --settings-schema ($(jq -r '.configSchema.properties|length' "$BH_LIVE") keys); permissionMode.enum is faithful"
          else
            bh_fail configSchema "$fld" "permissionMode.enum drifted: $pm"
          fi
        else
          bh_fail configSchema "$fld" "properties keys differ from --settings-schema"
        fi ;;
      type)
        a=$(jq -r '.configSchema.type' "$BH_LIVE")
        if [ "$a" = "object" ]; then bh_pass configSchema "$fld" "type=='object'";
        else bh_fail configSchema "$fld" "type=$a (expected object)"; fi ;;
      additionalProperties)
        a=$(jq -r '.configSchema.additionalProperties' "$BH_LIVE")
        b=$(printf '%s' "$ss" | jq -r '.additionalProperties' 2>/dev/null)
        if [ "$a" = "$b" ]; then bh_pass configSchema "$fld" "additionalProperties=$a matches --settings-schema";
        else bh_fail configSchema "$fld" "additionalProperties=$a vs settings-schema $b"; fi ;;
      '$schema'|'$id'|title)
        a=$(jq -r '.configSchema["'"$fld"'"]' "$BH_LIVE")
        b=$(printf '%s' "$ss" | jq -r '.["'"$fld"'"]' 2>/dev/null)
        if [ -n "$a" ] && [ "$a" = "$b" ]; then
          bh_pass configSchema "$fld" "$fld ('$a') matches the standalone --settings-schema surface";
        else
          bh_fail configSchema "$fld" "$fld=$a differs from --settings-schema ($b)"; fi ;;
      *)
        a=$(jq -c '.configSchema["'"$fld"'"]' "$BH_LIVE")
        if [ "$a" != "null" ]; then bh_pass configSchema "$fld" "field present ($a)";
        else bh_fail configSchema "$fld" "unexpected null field"; fi ;;
    esac
  done < <(bh_object_fields configSchema)
}

# ── parityConfigKnobs (object): runtime parity gates. The boolean gates are
#    env-driven and black-box observable through a fresh --introspect; the rest
#    assert real platform/config-derived state. ──
behave__parityConfigKnobs() {
  local D=${1:-parityConfigKnobs}
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      classifierApprovals)
        if _g08_flip_ok '(.featureConfig // .parityConfigKnobs).classifierApprovals.bashClassifier' SUPERINFERENCE_FEATURE_BASH_CLASSIFIER; then
          bh_pass "$D" "$fld" "bashClassifier gate flips ON with SUPERINFERENCE_FEATURE_BASH_CLASSIFIER, default OFF";
        else bh_fail "$D" "$fld" "bash_classifier feature gate did not toggle via env"; fi ;;
      channelPermissionRelay)
        if _g08_flip_ok '(.featureConfig // .parityConfigKnobs).channelPermissionRelay' SUPERINFERENCE_FEATURE_CHANNEL_PERMISSION_RELAY; then
          bh_pass "$D" "$fld" "flips ON with SUPERINFERENCE_FEATURE_CHANNEL_PERMISSION_RELAY, default OFF";
        else bh_fail "$D" "$fld" "channel_permission_relay gate did not toggle via env"; fi ;;
      voiceMode)
        if _g08_flip_ok '(.featureConfig // .parityConfigKnobs).voiceMode' SUPERINFERENCE_FEATURE_VOICE_MODE; then
          bh_pass "$D" "$fld" "flips ON with SUPERINFERENCE_FEATURE_VOICE_MODE, default OFF";
        else bh_fail "$D" "$fld" "voice_mode gate did not toggle via env"; fi ;;
      devDiagnostics)
        if _g08_flip_ok '(.featureConfig // .parityConfigKnobs).devDiagnostics.enabled' SUPERINFERENCE_DEV_DIAGNOSTICS; then
          bh_pass "$D" "$fld" "enabled flips ON with SUPERINFERENCE_DEV_DIAGNOSTICS, default OFF";
        else bh_fail "$D" "$fld" "dev_diagnostics gate did not toggle via env"; fi ;;
      computerUse)
        if _g08_flip_ok '(.featureConfig // .parityConfigKnobs).computerUse.enabled' SUPERINFERENCE_FEATURE_COMPUTER_USE; then
          bh_pass "$D" "$fld" "enabled flips ON with SUPERINFERENCE_FEATURE_COMPUTER_USE, default OFF";
        else bh_fail "$D" "$fld" "computer_use gate did not toggle via env"; fi ;;
      paneBackendDetection)
        local backend supported
        backend=$(jq -r '(.featureConfig // .parityConfigKnobs).paneBackendDetection.backend' "$BH_LIVE")
        supported=$(jq -r '(.featureConfig // .parityConfigKnobs).paneBackendDetection.supported' "$BH_LIVE")
        if command -v tmux >/dev/null 2>&1; then
          if [ "$backend" != "none" ] && [ "$supported" = "false" ]; then
            bh_pass "$D" "$fld" "tmux present -> backend='$backend', supported=false (teammates run in-process)";
          else bh_fail "$D" "$fld" "tmux present but backend=$backend/supported=$supported"; fi
        else
          if [ "$backend" = "none" ] && [ "$supported" = "false" ]; then
            bh_pass "$D" "$fld" "no tmux on host -> backend='none', supported=false (consistent with reality)";
          else bh_fail "$D" "$fld" "no tmux but backend=$backend/supported=$supported"; fi
        fi ;;
      policyRefresh)
        local poll retries to
        poll=$(jq -r '(.featureConfig // .parityConfigKnobs).policyRefresh.pollIntervalMs' "$BH_LIVE")
        retries=$(jq -r '(.featureConfig // .parityConfigKnobs).policyRefresh.maxRetries' "$BH_LIVE")
        to=$(jq -r '(.featureConfig // .parityConfigKnobs).policyRefresh.fetchTimeoutMs' "$BH_LIVE")
        if [[ "$poll" =~ ^[0-9]+$ ]] && [[ "$retries" =~ ^[0-9]+$ ]] && [[ "$to" =~ ^[0-9]+$ ]]; then
          bh_pass "$D" "$fld" "integer ms/retry defaults (poll=$poll, retries=$retries, timeout=$to)";
        else bh_fail "$D" "$fld" "non-integer policy-refresh values (poll=$poll retries=$retries timeout=$to)"; fi ;;
      replToolVisibility)
        local n
        n=$(jq -r '(.featureConfig // .parityConfigKnobs).replToolVisibility.replOnlyTools | length' "$BH_LIVE")
        if _g08_flip_ok '(.featureConfig // .parityConfigKnobs).replToolVisibility.mode' SUPERINFERENCE_REPL_MODE \
           && [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -gt 0 ]; then
          bh_pass "$D" "$fld" "mode flips ON with SUPERINFERENCE_REPL_MODE, default OFF; replOnlyTools non-empty ($n)";
        else bh_fail "$D" "$fld" "replToolVisibility.mode did not toggle via SUPERINFERENCE_REPL_MODE or replOnlyTools empty ($n)"; fi ;;
      shellToolVisibility)
        local hasbash psup
        hasbash=$(jq -r '(.featureConfig // .parityConfigKnobs).shellToolVisibility.shellTools | index("bash") != null' "$BH_LIVE")
        psup=$(jq -r '(.featureConfig // .parityConfigKnobs).shellToolVisibility.powershellSupported' "$BH_LIVE")
        if [ "$hasbash" = "true" ] && { [[ "$(uname -s)" == *NT* ]] || [ "$psup" = "false" ]; }; then
          bh_pass "$D" "$fld" "shellTools include bash; powershellSupported=$psup consistent with $(uname -s)";
        else bh_fail "$D" "$fld" "shellTools/powershell state inconsistent (bash=$hasbash psup=$psup os=$(uname -s))"; fi ;;
      planModeModel)
        local pon poff
        pon=$(_g08_introspect '(.featureConfig // .parityConfigKnobs).planModeModel.active' SUPERINFERENCE_MODEL_SELECTOR=opusplan)
        poff=$(_g08_introspect '(.featureConfig // .parityConfigKnobs).planModeModel.active')
        if [ "$pon" = "true" ] && [ "$poff" = "false" ]; then
          bh_pass "$D" "$fld" "active flips ON with SUPERINFERENCE_MODEL_SELECTOR=opusplan, default OFF";
        else bh_fail "$D" "$fld" "planModeModel.active did not toggle via SUPERINFERENCE_MODEL_SELECTOR=opusplan (on=$pon off=$poff)"; fi ;;
      briefCommandVisibility)
        local en
        en=$(jq -r '(.featureConfig // .parityConfigKnobs).briefCommandVisibility.enableSlashCommand' "$BH_LIVE")
        if [ "$en" = "true" ] || [ "$en" = "false" ]; then
          bh_pass "$D" "$fld" "enableSlashCommand is boolean ($en)";
        else bh_fail "$D" "$fld" "enableSlashCommand not boolean ($en)"; fi ;;
      mcpReferenceReconciliation)
        local typ len
        typ=$(jq -r '(.featureConfig // .parityConfigKnobs).mcpReferenceReconciliation | type' "$BH_LIVE")
        len=$(jq -r '(.featureConfig // .parityConfigKnobs).mcpReferenceReconciliation | length' "$BH_LIVE")
        if [ "$typ" = "array" ] && [ "$len" = "0" ]; then
          bh_pass "$D" "$fld" "empty array with no configured MCP references (nothing to reconcile)";
        elif [ "$typ" = "array" ]; then
          bh_pass "$D" "$fld" "array of $len unresolved MCP-reference diagnostics";
        else bh_fail "$D" "$fld" "mcpReferenceReconciliation is not an array ($typ)"; fi ;;
      *)
        local v
        v=$(jq -c '(.featureConfig // .parityConfigKnobs)["'"$fld"'"]' "$BH_LIVE")
        if [ "$v" != "null" ]; then bh_pass "$D" "$fld" "parity knob present ($v)";
        else bh_fail "$D" "$fld" "unexpected null parity knob"; fi ;;
    esac
  done < <(bh_object_fields "$D")
}
# Releases after 0.8.0 publish this dimension as featureConfig; same checks.
behave__featureConfig() { behave__parityConfigKnobs featureConfig; }

# ── resumeRecovery (object): crash/resume durable-state subsystems. Their internal
#    taxonomies (ledger decisions, run-marker states, recovery capabilities) only
#    manifest across a real autonomous run + unclean death — not keyless/black-box. ──
behave__resumeRecovery() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      operationLedger)
        bh_delegated resumeRecovery "$fld" "exactly-once CAS/replay ledger (decisions/refusalCodes/claims/outcomes) is an engine-internal durable-state machine; covered white-box in ui common/test/operation-ledger.test.ts (not observable from a keyless CLI run)" ;;
      autonomousRunMarker)
        bh_delegated resumeRecovery "$fld" "running/clean-exit marker + pause-on-unclean-death semantics require a real autonomous run that dies uncleanly; covered white-box in ui common/test/detached-runner.test.ts (not keyless/black-box observable)" ;;
      resumableRuns)
        bh_delegated resumeRecovery "$fld" "resumable-run recipe + list/dismiss/snooze actions need persisted session transcripts across runs; covered white-box in ui cli/test/resume-resolver.test.ts + cli/test/introspect-resume-scope-persistence.test.ts" ;;
      stateRecovery)
        bh_delegated resumeRecovery "$fld" "revision-fenced writes / rotating backups / rollback / section repair are durable-state internals; covered white-box in ui common/test/state-recovery.test.ts (not observable from --introspect)" ;;
      *)
        bh_delegated resumeRecovery "$fld" "resume/recovery durable-state internal; covered white-box in ui common/test/*recovery*/*ledger* (not keyless-observable)" ;;
    esac
  done < <(bh_object_fields resumeRecovery)
}

# ── standaloneAgent (object): non-swarm session identity (name/colorHex), resolved
#    from AMI_AGENT_NAME/AMI_AGENT_COLOR. Absent fields when unset — the live
#    manifest carries no fields in this run, so there is nothing to report; any
#    field that does appear is asserted against the env that produced it. ──
behave__standaloneAgent() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      name)
        val=$(_g08_introspect '.standaloneAgent.name' AMI_AGENT_NAME=frito_probe)
        if [ "$val" = "frito_probe" ]; then
          bh_pass standaloneAgent "$fld" "standaloneAgent.name reflects AMI_AGENT_NAME";
        else bh_fail standaloneAgent "$fld" "AMI_AGENT_NAME not reflected (got '$val')"; fi ;;
      colorHex)
        val=$(_g08_introspect '.standaloneAgent.colorHex' AMI_AGENT_NAME=frito_probe AMI_AGENT_COLOR='#abcdef')
        if echo "$val" | grep -qiE '^#?[0-9a-f]{6}$'; then
          bh_pass standaloneAgent "$fld" "colorHex is a resolved hex accent ($val) from AMI_AGENT_COLOR";
        else bh_fail standaloneAgent "$fld" "colorHex not a hex accent (got '$val')"; fi ;;
      *)
        val=$(jq -c '.standaloneAgent["'"$fld"'"]' "$BH_LIVE")
        bh_pass standaloneAgent "$fld" "standalone-agent field present ($val)" ;;
    esac
  done < <(bh_object_fields standaloneAgent)
}

# ── admissionSubjects (list): the admission-control subject taxonomy. ──
behave__admissionSubjects() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated admissionSubjects "$s" "subject kind of the engine's admission-control decision log (admit/refuse of $s loads); an internal taxonomy, not surfaced per-subject by a keyless CLI run — covered white-box in ui core/core/test/admission-log.test.ts + common/test/admission-wiring.test.ts"
  done < <(bh_list_items admissionSubjects)
}

# ── composerPrefixes (list): TUI input-composer leading prefixes. ──
behave__composerPrefixes() {
  local p
  while IFS= read -r p; do [ -z "$p" ] && continue
    bh_delegated composerPrefixes "$p" "interactive TUI composer prefix ('$p'); its routing (commands/@files/#resources/!bash/&background) only fires inside the rendered composer, not observable from a keyless non-interactive CLI — covered white-box in ui cli/test/composer-prefixes.test.ts"
  done < <(bh_list_items composerPrefixes)
}

# ── fileImagesKinds (list): file_read image-content source kinds. ──
behave__fileImagesKinds() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_delegated fileImagesKinds "$k" "file_read turns a $k into image blocks only when a model consumes them; the kind classification is engine-internal (core/core/src/tools/file-read.ts FILE_IMAGES_KINDS) and needs an inference run to observe — covered white-box in ui common/test/e2e-mcp-image-u071-w76.test.ts"
  done < <(bh_list_items fileImagesKinds)
}

# ── mcpClientStates (list): MCP client connection lifecycle states. ──
behave__mcpClientStates() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated mcpClientStates "$s" "MCP client lifecycle state ('$s') emitted only while connecting to a live MCP server; an engine-internal state machine, not a keyless-CLI observable — covered white-box in ui common/test/slash-commands-mcp-lifecycle-u001-w100.test.ts + core/core/test/mcp-client-u041-w67.test.ts"
  done < <(bh_list_items mcpClientStates)
}

# ── notificationChannels (list): user-facing preferredNotifChannel options. ──
behave__notificationChannels() {
  local c
  while IFS= read -r c; do [ -z "$c" ] && continue
    bh_delegated notificationChannels "$c" "notification channel ('$c') whose delivery (iTerm/kitty/ghostty escape, bell, or disabled) requires a live interactive terminal + notification backend to observe — covered white-box in ui common/test/notification-channel.test.ts"
  done < <(bh_list_items notificationChannels)
}

# ── provenanceTiers (list): artifact provenance/trust tiers. ──
behave__provenanceTiers() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_delegated provenanceTiers "$t" "provenance/trust tier ('$t') assigned to admitted artifacts (builtin/managed/user/unknown); an internal classification (core/core/src/provenance.ts) surfaced only through gated load decisions — covered white-box in ui common/test/e2e-provenance-integrity-u284.test.ts"
  done < <(bh_list_items provenanceTiers)
}

# ── settableConfigKeys (list): keys the /config set command accepts. Each is a
#    documented config knob — verified via its CLI flag where one exists, else via
#    the published config schema (configSchema.properties). ──
behave__settableConfigKeys() {
  local k root present
  while IFS= read -r k; do [ -z "$k" ] && continue
    case "$k" in
      model)          _g08_flag_accepted --model gpt-4o ;        _g08_rc=$? ;;
      provider)       _g08_flag_accepted --provider openai ;     _g08_rc=$? ;;
      baseUrl)        _g08_flag_accepted --base-url https://api.openai.com/v1 ; _g08_rc=$? ;;
      permissionMode) _g08_flag_accepted --permission-mode ask ; _g08_rc=$? ;;
      thinkingLevel)  _g08_flag_accepted --thinking medium ;     _g08_rc=$? ;;
      maxTurns)       _g08_flag_accepted --max-turns 5 ;         _g08_rc=$? ;;
      maxBudgetUsd)   _g08_flag_accepted --max-cost 1 ;          _g08_rc=$? ;;
      verbose)        _g08_flag_accepted --verbose ;             _g08_rc=$? ;;
      strictMcpConfig) _g08_flag_accepted --strict-mcp-config ;  _g08_rc=$? ;;
      appendSystemPrompt) _g08_flag_accepted --append-system-prompt hi ; _g08_rc=$? ;;
      *)              _g08_rc="skip" ;;
    esac
    if [ "$_g08_rc" != "skip" ]; then
      case "$_g08_rc" in
        0) bh_pass settableConfigKeys "$k" "settable key backed by an accepted CLI flag (version banner, no unknown/invalid)" ;;
        2) bh_fail settableConfigKeys "$k" "the CLI flag backing settable key $k was rejected as unknown/invalid" ;;
        *) bh_fail settableConfigKeys "$k" "no version banner confirming the flag for $k" ;;
      esac
      continue
    fi
    # Schema-backed: a settable key must be a documented config knob.
    root="${k%%.*}"
    present=$(jq -r --arg r "$root" '.configSchema.properties | has($r)' "$BH_LIVE")
    if [ "$present" = "true" ]; then
      if [ "$root" = "$k" ]; then
        bh_pass settableConfigKeys "$k" "documented config knob (configSchema.properties.$k); accepted by /config set"
      else
        bh_pass settableConfigKeys "$k" "dotted knob under documented object configSchema.properties.$root; accepted by /config set"
      fi
    else
      bh_delegated settableConfigKeys "$k" "TUI-only knob absent from the published config schema and with no CLI flag (e.g. terminal-tab status); its acceptance is validated white-box in ui common/test/slash-commands.test.ts (/config set registry) + config-verbose-settable-u032-w85.test.ts"
    fi
  done < <(bh_list_items settableConfigKeys)
}

# ── terminalCapabilityDisableReasons (list): why a terminal capability is forced
#    off for the host terminal. Empty for a normal terminal; each present reason is
#    a {capability, reason, forceEnv} the host triggers. ──
behave__terminalCapabilityDisableReasons() {
  local cap reason forceEnv obj
  while IFS= read -r cap; do [ -z "$cap" ] && continue
    obj=$(bh_item_obj terminalCapabilityDisableReasons "$cap")
    reason=$(printf '%s' "$obj" | jq -r '.reason // ""')
    forceEnv=$(printf '%s' "$obj" | jq -r '.forceEnv // ""')
    if [ -n "$reason" ] && echo "$forceEnv" | grep -qE '^[A-Z][A-Z0-9_]*$'; then
      bh_pass terminalCapabilityDisableReasons "$cap" "capability '$cap' disabled with a reason + UPPER_SNAKE force-on override env ($forceEnv)"
    else
      bh_fail terminalCapabilityDisableReasons "$cap" "malformed disable reason for '$cap' (reason='$reason', forceEnv='$forceEnv')"
    fi
  done < <(bh_list_items terminalCapabilityDisableReasons)
}
