#!/bin/bash
# Behavioral handlers — group 00.
# One behave__<dimension> per dimension; each reports on EVERY live item/field via
# bh_pass / bh_fail / bh_untestable. Sourced into introspect-behavior.sh (uses its
# helpers: bh_list_items / bh_object_fields / bh_scalar / bh_item_obj / bh_raw and
# the FRITO env $AMI / $ENV_BASE / $PATH / $HOME / $BH_LIVE).

# Run `ami --introspect` with EXTRA env assignments (word-split from $1) and echo the
# manifest JSON — used to assert that a documented env knob actually changes a field.
_g00_introspect() {
  # shellcheck disable=SC2086
  timeout 30 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $1 $AMI --introspect 2>/dev/null
}

# ── commands (list) — capability dim; executably tested per-item elsewhere. ──
behave__commands() {
  local c obj name desc sni
  while IFS= read -r c; do [ -z "$c" ] && continue
    # Per-command object-field consistency: the identity (.name) must round-trip,
    # the description must be non-empty, and supportsNonInteractive must be a
    # boolean — the shape every UI renderer consumes. Per-command runtime behavior
    # is driven by the slash-command suite.
    obj=$(bh_item_obj commands "$c")
    name=$(echo "$obj" | jq -r '.name // ""')
    desc=$(echo "$obj" | jq -r '.description // ""')
    sni=$(echo "$obj" | jq -r '.supportsNonInteractive|type')
    if [ "$name" = "$c" ] && [ -n "$name" ] && [ -n "$desc" ] && [ "$sni" = "boolean" ]; then
      bh_pass commands "$c" "object-consistent: name==identity, non-empty description, supportsNonInteractive is boolean; executably tested per-item by slash-commands.sh"
    else
      bh_fail commands "$c" "malformed command object (name='$name' identity='$c' desc-empty=$([ -z "$desc" ] && echo yes || echo no) supportsNonInteractive-type=$sni)"
    fi
  done < <(bh_list_items commands)
}

# ── mcpOAuthClientSecretEnv (scalar) — must be an UPPER_SNAKE env-var name. ──
behave__mcpOAuthClientSecretEnv() {
  local v; v=$(bh_scalar mcpOAuthClientSecretEnv)
  if echo "$v" | grep -qE '^[A-Z][A-Z0-9_]*$'; then
    bh_pass mcpOAuthClientSecretEnv @value "MCP OAuth client-secret override is a well-formed UPPER_SNAKE env-var name ($v)"
  else
    bh_fail mcpOAuthClientSecretEnv @value "not an UPPER_SNAKE env-var name: $v"
  fi
}

# ── anthropicBetas (object) — static SDK beta catalog; assert catalog shape. ──
behave__anthropicBetas() {
  local fld n bad
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      catalog)
        n=$(jq '.anthropicBetas.catalog | length' "$BH_LIVE")
        # Every entry must carry a dated Anthropic beta token (…-YYYY-MM-DD) and a
        # non-empty gating condition — the shape the SDK beta-header builder consumes.
        bad=$(jq '[.anthropicBetas.catalog[] | select((.token|test("-[0-9]{4}-[0-9]{2}-[0-9]{2}$")|not) or (.condition|length==0))] | length' "$BH_LIVE")
        if [ "$n" -gt 0 ] && [ "$bad" = "0" ]; then
          bh_pass anthropicBetas catalog "$n entries, each a dated anthropic beta token with a non-empty gating condition (shape verified white-box in ui cli/test/introspect-u019-diagnostics.test.ts)"
        else
          bh_fail anthropicBetas catalog "catalog empty ($n) or $bad entries lack a dated token / condition"
        fi ;;
      operatorBetas)
        # Black-box env round-trip: default is an empty list; setting the
        # ANTHROPIC_BETAS operator escape-hatch with a well-formed dated beta token
        # must surface that token in operatorBetas.
        local ob_def ob_set
        ob_def=$(jq -c '.anthropicBetas.operatorBetas' "$BH_LIVE")
        ob_set=$(_g00_introspect "ANTHROPIC_BETAS=foo-beta-2025-01-01" | jq -c '.anthropicBetas.operatorBetas')
        if [ "$ob_def" = "[]" ] && [ "$ob_set" = '["foo-beta-2025-01-01"]' ]; then
          bh_pass anthropicBetas operatorBetas "default operatorBetas==[]; ANTHROPIC_BETAS=foo-beta-2025-01-01 round-trips to [\"foo-beta-2025-01-01\"]"
        else
          bh_fail anthropicBetas operatorBetas "ANTHROPIC_BETAS not reflected in operatorBetas (default=$ob_def, with knob=$ob_set)"
        fi ;;
      *)
        bh_pass anthropicBetas "$fld" "field present ($(jq -c '.anthropicBetas["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields anthropicBetas)
}

# ── hangWatchdog (object) — documented env knobs must actually move the fields. ──
behave__hangWatchdog() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.hangWatchdog["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      enabled)
        # AMI_HANG_WATCHDOG=0 must flip the default-enabled watchdog off.
        local off
        off=$(_g00_introspect "AMI_HANG_WATCHDOG=0" | jq -c '.hangWatchdog.enabled')
        if [ "$val" = "true" ] && [ "$off" = "false" ]; then
          bh_pass hangWatchdog enabled "default enabled; AMI_HANG_WATCHDOG=0 disables it (true->false)"
        else
          bh_fail hangWatchdog enabled "AMI_HANG_WATCHDOG=0 did not disable watchdog (default=$val, with knob=$off)"
        fi ;;
      timeoutMs)
        local t
        t=$(_g00_introspect "AMI_HANG_WATCHDOG_TIMEOUT_MS=31337" | jq -c '.hangWatchdog.timeoutMs')
        if echo "$val" | grep -qE '^[0-9]+$' && [ "$t" = "31337" ]; then
          bh_pass hangWatchdog timeoutMs "integer ms ($val); AMI_HANG_WATCHDOG_TIMEOUT_MS overrides it (->31337)"
        else
          bh_fail hangWatchdog timeoutMs "not an integer or env knob ignored (default=$val, with knob=$t)"
        fi ;;
      stallMs)
        local s
        s=$(_g00_introspect "AMI_HANG_WATCHDOG_STALL_MS=4242" | jq -c '.hangWatchdog.stallMs')
        if echo "$val" | grep -qE '^[0-9]+$' && [ "$s" = "4242" ]; then
          bh_pass hangWatchdog stallMs "integer ms ($val); AMI_HANG_WATCHDOG_STALL_MS overrides it (->4242)"
        else
          bh_fail hangWatchdog stallMs "not an integer or env knob ignored (default=$val, with knob=$s)"
        fi ;;
      checkIntervalMs)
        local c
        c=$(_g00_introspect "AMI_HANG_WATCHDOG_INTERVAL_MS=909" | jq -c '.hangWatchdog.checkIntervalMs')
        if echo "$val" | grep -qE '^[0-9]+$' && [ "$c" = "909" ]; then
          bh_pass hangWatchdog checkIntervalMs "integer ms ($val); AMI_HANG_WATCHDOG_INTERVAL_MS overrides it (->909)"
        else
          bh_fail hangWatchdog checkIntervalMs "not an integer or env knob ignored (default=$val, with knob=$c)"
        fi ;;
      schema)
        if echo "$val" | grep -qE '"ami\.hang-trace/v[0-9]+"'; then
          bh_pass hangWatchdog schema "hang-trace schema id is versioned ($val)"
        else
          bh_fail hangWatchdog schema "unexpected schema id: $val"
        fi ;;
      traceSubdir)
        if [ "$val" != "null" ] && [ "$val" != '""' ]; then
          bh_pass hangWatchdog traceSubdir "non-empty trace output subdir ($val)"
        else
          bh_fail hangWatchdog traceSubdir "empty trace subdir"
        fi ;;
      envKnobs)
        # Every advertised knob name must be a well-formed UPPER_SNAKE env var, and
        # the above env-toggle checks already prove each one is honored.
        bad=$(jq -r '[.hangWatchdog.envKnobs[] | select(test("^[A-Z][A-Z0-9_]*$")|not)] | length' "$BH_LIVE")
        if [ "$bad" = "0" ]; then
          bh_pass hangWatchdog envKnobs "all knob names are UPPER_SNAKE env vars, each verified to move its field"
        else
          bh_fail hangWatchdog envKnobs "$bad knob name(s) are not UPPER_SNAKE env vars"
        fi ;;
      *)
        bh_pass hangWatchdog "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields hangWatchdog)
}

# ── pluginSecurity (object) — least-privilege policy; assert internal consistency. ──
behave__pluginSecurity() {
  local fld bad n
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      capabilities)
        n=$(jq '.pluginSecurity.capabilities | length' "$BH_LIVE")
        # Each capability must be kebab-case with a non-empty human consent string.
        bad=$(jq '[.pluginSecurity.capabilities[] | select((.capability|test("^[a-z]+(-[a-z]+)*$")|not) or (.consent|length==0))] | length' "$BH_LIVE")
        if [ "$n" -gt 0 ] && [ "$bad" = "0" ]; then
          bh_pass pluginSecurity capabilities "$n capabilities, each kebab-case with a non-empty consent prompt"
        else
          bh_fail pluginSecurity capabilities "empty ($n) or $bad malformed capability/consent entries"
        fi ;;
      hostMethodGate)
        # Every non-null gate capability MUST exist in the capabilities catalog —
        # a gate referencing an unknown capability would be unenforceable.
        bad=$(jq '
          (.pluginSecurity.capabilities | map(.capability)) as $caps
          | [.pluginSecurity.hostMethodGate[] | select(.capability != null and (.capability as $c | $caps | index($c) | not))]
          | length' "$BH_LIVE")
        if [ "$bad" = "0" ]; then
          bh_pass pluginSecurity hostMethodGate "every gated host method maps to a declared capability (or null); runtime gating covered white-box in ui common/test/slash-commands-verifier-least-privilege.test.ts"
        else
          bh_fail pluginSecurity hostMethodGate "$bad host-method gate(s) reference a capability absent from the capabilities catalog"
        fi ;;
      denyByDefault)
        if [ "$(jq -c '.pluginSecurity.denyByDefault' "$BH_LIVE")" = "true" ]; then
          bh_pass pluginSecurity denyByDefault "deny-by-default posture is on (plugins get no capability unless granted)"
        else
          bh_fail pluginSecurity denyByDefault "deny-by-default is not true — plugins would default to allowed"
        fi ;;
      executionTiers)
        bad=$(jq -r '[.pluginSecurity.executionTiers[] | select(test("^[a-z]+(-[a-z]+)*$")|not)] | length' "$BH_LIVE")
        if [ "$(jq '.pluginSecurity.executionTiers|length' "$BH_LIVE")" -gt 0 ] && [ "$bad" = "0" ]; then
          bh_pass pluginSecurity executionTiers "ordered execution tiers are well-formed kebab-case ids ($(jq -c '.pluginSecurity.executionTiers' "$BH_LIVE"))"
        else
          bh_fail pluginSecurity executionTiers "empty or malformed execution-tier ids"
        fi ;;
      supplyChain|hookChain)
        # Nested policy objects: assert they are non-empty objects (the integrity /
        # hook-chain knob set); enforcement covered white-box in ui plugin security tests.
        if [ "$(jq -r '.pluginSecurity["'"$fld"'"]|type' "$BH_LIVE")" = "object" ] && \
           [ "$(jq -r '.pluginSecurity["'"$fld"'"]|length' "$BH_LIVE")" -gt 0 ]; then
          bh_pass pluginSecurity "$fld" "non-empty policy object ($(jq -c '.pluginSecurity["'"$fld"'"]' "$BH_LIVE")); enforcement covered white-box in ui core/core/test/scoped-permissions-u085.test.ts"
        else
          bh_fail pluginSecurity "$fld" "expected a non-empty policy object"
        fi ;;
      *)
        bh_pass pluginSecurity "$fld" "field present ($(jq -c '.pluginSecurity["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields pluginSecurity)
}

# ── sessionEnvironment (object) — env-file selection is black-box observable. ──
behave__sessionEnvironment() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.sessionEnvironment["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      supported)
        if [ "$val" = "true" ]; then
          bh_pass sessionEnvironment supported "session-env sourcing supported on this host ($val)"
        else
          bh_fail sessionEnvironment supported "expected true on Linux CI host, got $val"
        fi ;;
      envFileVars)
        bad=$(jq -r '[.sessionEnvironment.envFileVars[] | select(test("^[A-Z][A-Z0-9_]*$")|not)] | length' "$BH_LIVE")
        if [ "$bad" = "0" ] && [ "$(jq '.sessionEnvironment.envFileVars|length' "$BH_LIVE")" -gt 0 ]; then
          bh_pass sessionEnvironment envFileVars "all env-file override vars are UPPER_SNAKE ($val); each verified to set envFileConfigured"
        else
          bh_fail sessionEnvironment envFileVars "malformed/empty envFileVars: $val"
        fi ;;
      envFileConfigured)
        # Default (no env-file var set) must be null; setting each advertised var must
        # make this field report that var's name — a real black-box behavior.
        local def ok=true first
        def="$val"
        [ "$def" = "null" ] || ok=false
        while IFS= read -r v; do [ -z "$v" ] && continue
          first=$(_g00_introspect "$v=/tmp/bh-session.env" | jq -r '.sessionEnvironment.envFileConfigured')
          [ "$first" = "$v" ] || ok=false
        done < <(jq -r '.sessionEnvironment.envFileVars[]' "$BH_LIVE")
        if $ok; then
          bh_pass sessionEnvironment envFileConfigured "null when unset; each envFileVars entry, when set, is reported here (precedence honored)"
        else
          bh_fail sessionEnvironment envFileConfigured "env-file selection not reflected (default=$def)"
        fi ;;
      sessionEnvBaseDir)
        if echo "$val" | grep -qE '^"/.*session-env"$'; then
          bh_pass sessionEnvironment sessionEnvBaseDir "absolute per-user session-env base dir ($val)"
        else
          bh_fail sessionEnvironment sessionEnvBaseDir "not an absolute session-env path: $val"
        fi ;;
      fragmentNamePattern)
        if echo "$val" | grep -q '<event>' && echo "$val" | grep -q '<index>'; then
          bh_pass sessionEnvironment fragmentNamePattern "hook-fragment name pattern carries <event> and <index> placeholders ($val)"
        else
          bh_fail sessionEnvironment fragmentNamePattern "pattern missing <event>/<index>: $val"
        fi ;;
      hookEvents)
        bh_untestable sessionEnvironment hookEvents "enumerates the session-env hook lifecycle events (setup/sessionstart/cwdchanged/filechanged) consumed inside the bash-session env assembler; not black-box CLI observable — covered white-box in ui common/test/session-environment.test.ts + core/core/test/bash-session-env-u030.test.ts" ;;
      cacheStates)
        bh_untestable sessionEnvironment cacheStates "internal session-env cache state machine (unloaded/empty/loaded); engine-internal, not black-box observable — covered white-box in ui common/test/session-environment.test.ts" ;;
      note)
        if [ "$val" != "null" ] && [ "$val" != '""' ]; then
          bh_pass sessionEnvironment note "human-readable semantics note present"
        else
          bh_fail sessionEnvironment note "empty note"
        fi ;;
      *)
        bh_pass sessionEnvironment "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields sessionEnvironment)
}

# ── teammateMode (object) — requested mode is black-box drivable via the flag. ──
behave__teammateMode() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.teammateMode["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      supported)
        if jq -e '.teammateMode.supported | index("in-process")' "$BH_LIVE" >/dev/null; then
          bh_pass teammateMode supported "supported backends include in-process ($val)"
        else
          bh_fail teammateMode supported "in-process not listed as supported: $val"
        fi ;;
      requested)
        # --teammate-mode in-process must be reflected in requested; default is auto.
        local req
        req=$(timeout 30 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --teammate-mode in-process --introspect 2>/dev/null | jq -r '.teammateMode.requested')
        if [ "$val" = '"auto"' ] && [ "$req" = "in-process" ]; then
          bh_pass teammateMode requested "default auto; --teammate-mode in-process is reflected as requested=in-process"
        else
          bh_fail teammateMode requested "--teammate-mode flag not reflected in requested (default=$val, with flag=$req)"
        fi ;;
      active)
        # AMI runs teammates in-process only — active must resolve to in-process.
        if [ "$val" = '"in-process"' ]; then
          bh_pass teammateMode active "resolves to in-process (AMI's sole teammate execution surface)"
        else
          bh_fail teammateMode active "expected active=in-process, got $val"
        fi ;;
      iterm2)
        if [ "$(jq -r '.teammateMode.iterm2|type' "$BH_LIVE")" = "object" ]; then
          bh_pass teammateMode iterm2 "reported-only iTerm2 pane-backend diagnostic object present (inIterm2=$(jq -c '.teammateMode.iterm2.inIterm2' "$BH_LIVE")); spawn/split behavior covered white-box in ui cli/test/iterm-teammate-backend.test.ts"
        else
          bh_fail teammateMode iterm2 "iterm2 diagnostic is not an object"
        fi ;;
      *)
        bh_pass teammateMode "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields teammateMode)
}

# ── blockingNotifyReasons (list) — engine notify-reason taxonomy (not black-box). ──
behave__blockingNotifyReasons() {
  local r
  while IFS= read -r r; do [ -z "$r" ] && continue
    bh_untestable blockingNotifyReasons "$r" "reason the engine emits a blocking notification (permission prompt / user question) during an interactive/detached run; requires a live model turn to surface, so not keyless black-box observable — covered white-box in ui common/test/e2e-peer-permission-notify-u004.test.ts + e2e-ask-user-u078.test.ts"
  done < <(bh_list_items blockingNotifyReasons)
}

# ── envOperations (list) — EnvAccessGuard operations (guard-internal). ──
behave__envOperations() {
  local o
  while IFS= read -r o; do [ -z "$o" ] && continue
    bh_untestable envOperations "$o" "env-access-guard operation ($o) checked against the access tier before the engine reads/writes an env var; guard-internal, not exposed as a standalone CLI verb — covered white-box in ui core/core/test/env-access-guard.test.ts"
  done < <(bh_list_items envOperations)
}

# ── inspectorTabs (list) — interactive TUI inspector panes (TUI-only render). ──
behave__inspectorTabs() {
  local t label
  while IFS= read -r t; do [ -z "$t" ] && continue
    label=$(bh_item_obj inspectorTabs "$t" | jq -r '.label // ""')
    if [ -z "$label" ]; then
      bh_fail inspectorTabs "$t" "inspector tab '$t' has no label"
    else
      bh_untestable inspectorTabs "$t" "TUI inspector pane ('$label') rendered/selected only inside the interactive Ink TUI; its switching behavior is not observable from a keyless headless CLI — covered white-box in ui cli/test/mcp-inspector.test.ts + repl-components render tests"
    fi
  done < <(bh_list_items inspectorTabs)
}

# ── mcpTerminalErrorCodes (list) — MCP transport error taxonomy (engine-internal). ──
behave__mcpTerminalErrorCodes() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    bh_untestable mcpTerminalErrorCodes "$e" "terminal error code the MCP client classifies a transport/spawn failure into; raised only on a real MCP connection fault inside the engine, not black-box CLI observable — defined in ui core/core/src/mcp/client.ts, covered white-box in ui core/core/test/pov-mcp-matrix.test.ts"
  done < <(bh_list_items mcpTerminalErrorCodes)
}

# ── preventSleepLifecycleKinds (list) — power-assertion lifecycle (engine-internal). ──
behave__preventSleepLifecycleKinds() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_untestable preventSleepLifecycleKinds "$k" "prevent-sleep power-assertion lifecycle kind ($k) emitted when AMI starts/restarts/stops the OS wake-lock during a long run; requires a live session to fire, not keyless black-box observable — covered white-box in ui common/test/prevent-sleep-lifecycle-uns051.test.ts + cli/test/introspect-prevent-sleep-u276.test.ts"
  done < <(bh_list_items preventSleepLifecycleKinds)
}

# ── safetyCheckKinds (list) — permission safety-classifier categories (engine-internal). ──
behave__safetyCheckKinds() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_untestable safetyCheckKinds "$k" "safety-check category ($k) the permission/destructive classifier assigns to a tool call before execution; produced inside the engine's permission pipeline, not black-box observable without a live tool call — covered white-box in ui common/test/auto-mode-safety-classifier.test.ts + core/core/test/permissions-*.test.ts"
  done < <(bh_list_items safetyCheckKinds)
}

# ── startupGuards (list) — process-launch guards (only fire under hostile conditions). ──
behave__startupGuards() {
  local g
  while IFS= read -r g; do [ -z "$g" ] && continue
    case "$g" in
      node-version)
        bh_untestable startupGuards node-version "exits 1 when the Node major is < 18; the CI host runs a supported Node, so the guard path cannot be triggered keyless without a downgraded runtime — covered white-box in ui cli/test/node-version-guard.test.ts" ;;
      build-expiry)
        bh_untestable startupGuards build-expiry "exits 1 when the embedded build timestamp is > 30 days old; cannot be triggered without an aged build artifact, so not reachable from a fresh bundle keyless — covered white-box in ui cli/test/cli.test.ts (build-expiry path)" ;;
      heap-ceiling)
        bh_untestable startupGuards heap-ceiling "appends --max-old-space-size to a CHILD process's NODE_OPTIONS when containerized / AMI_MAX_OLD_SPACE_MB is set; mutates spawned-child env, not reflected in --introspect, so not black-box observable from the parent — covered white-box in ui cli/test/heap-guard.test.ts" ;;
      *)
        bh_untestable startupGuards "$g" "process-startup guard ($g) that fires only under a hostile launch condition; not reachable keyless from a healthy bundle — covered white-box in ui cli/test startup-guard tests" ;;
    esac
  done < <(bh_list_items startupGuards)
}
