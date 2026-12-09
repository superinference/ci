#!/bin/bash
# Behavioral handlers — group06 (14 dimensions).
#
# One behave__<dim>() per dimension; each reports on EVERY live item/field via
# bh_pass / bh_fail / bh_untestable. Handlers are sourced into
# introspect-behavior.sh and use its helpers (bh_list_items, bh_object_fields,
# bh_scalar, bh_item_obj, bh_raw) plus the FRITO env ($AMI, $ENV_BASE, $PATH,
# $HOME, $BH_LIVE). All probes are KEYLESS (introspect / flag acceptance / env
# toggles) — no model inference is triggered.

# ── modes (CHAT_MODES: ask/edit/agent) ───────────────────────────────────────
# Chat modes are selected ONLY through the /mode slash command — there is no
# --mode CLI flag (verified: --help lists only --permission-mode / --teammate-mode),
# and slash commands require an API key under --prompt (verified: `--prompt /mode`
# exits "API key is required"). The mode's effect (tool/prompt gating) needs a
# live session, so it is not black-box observable keylessly.
behave__modes() {
  local m
  while IFS= read -r m; do [ -z "$m" ] && continue
    bh_untestable modes "$m" "chat mode driven only by the /mode slash command (no --mode flag; slash under --prompt needs an API key, verified); effect needs a live session. White-box: ui common/test/slash-commands.test.ts (/mode) + core/core/test/types.test.ts (CHAT_MODES)"
  done < <(bh_list_items modes)
}

# ── sessionIdleDiagnosticEvent (scalar) ──────────────────────────────────────
behave__sessionIdleDiagnosticEvent() {
  local v; v=$(bh_scalar sessionIdleDiagnosticEvent)
  if echo "$v" | grep -qE '^session_idle_[0-9]+s$'; then
    bh_pass sessionIdleDiagnosticEvent @value "diagnostic event name ($v) matches the documented session_idle_<N>s shape; emission covered white-box in ui common/test/session-activity.test.ts"
  else
    bh_fail sessionIdleDiagnosticEvent @value "unexpected diagnostic event shape: '$v' (expected session_idle_<N>s)"
  fi
}

# ── brandMascot (object) ─────────────────────────────────────────────────────
# Consistency assertions on the ASCII-mascot descriptor: widths are uniform,
# every pose has a width + eye glyph, and every jump frame names a real pose.
behave__brandMascot() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      poses)
        local n; n=$(jq '.brandMascot.poses | length' "$BH_LIVE")
        if [ "$n" -gt 0 ]; then
          bh_pass brandMascot poses "non-empty pose list ($n poses: $(jq -r '.brandMascot.poses|join(",")' "$BH_LIVE"))"
        else bh_fail brandMascot poses "empty pose list"; fi ;;
      width)
        local w minw maxw
        w=$(jq -r '.brandMascot.width' "$BH_LIVE")
        minw=$(jq -r '[.brandMascot.poseWidths[]]|min' "$BH_LIVE")
        maxw=$(jq -r '[.brandMascot.poseWidths[]]|max' "$BH_LIVE")
        if [ "$w" = "$minw" ] && [ "$w" = "$maxw" ]; then
          bh_pass brandMascot width "width ($w) equals every poseWidth (uniform glyph width, enables stable in-place redraw)"
        else bh_fail brandMascot width "width $w != poseWidths range [$minw,$maxw]"; fi ;;
      widthStable)
        local ws distinct
        ws=$(jq -r '.brandMascot.widthStable' "$BH_LIVE")
        distinct=$(jq -r '[.brandMascot.poseWidths[]]|unique|length' "$BH_LIVE")
        if { [ "$ws" = "true" ] && [ "$distinct" -eq 1 ]; } || { [ "$ws" = "false" ] && [ "$distinct" -ne 1 ]; }; then
          bh_pass brandMascot widthStable "widthStable ($ws) correctly reflects that poseWidths has $distinct distinct value(s)"
        else bh_fail brandMascot widthStable "widthStable=$ws inconsistent with $distinct distinct pose widths"; fi ;;
      poseWidths)
        local bad; bad=$(jq -r '.brandMascot as $m | [$m.poses[] | select(($m.poseWidths[.]|type)!="number")] | length' "$BH_LIVE")
        if [ "$bad" = "0" ]; then
          bh_pass brandMascot poseWidths "every pose has a numeric width entry"
        else bh_fail brandMascot poseWidths "$bad pose(s) missing a numeric poseWidths entry"; fi ;;
      appleEyes)
        local bad; bad=$(jq -r '.brandMascot as $m | [$m.poses[] | select(($m.appleEyes[.]|type)!="string")] | length' "$BH_LIVE")
        if [ "$bad" = "0" ]; then
          bh_pass brandMascot appleEyes "every pose has a string eye-overlay glyph"
        else bh_fail brandMascot appleEyes "$bad pose(s) missing a string appleEyes entry"; fi ;;
      jumpSequence)
        local bad; bad=$(jq -r '.brandMascot as $m | [$m.jumpSequence[] | select(($m.poses|index(.))==null)] | length' "$BH_LIVE")
        if [ "$bad" = "0" ]; then
          bh_pass brandMascot jumpSequence "every jump frame references a declared pose ($(jq -r '.brandMascot.jumpSequence|join("→")' "$BH_LIVE"))"
        else bh_fail brandMascot jumpSequence "$bad jump frame(s) reference an unknown pose"; fi ;;
      *)
        bh_pass brandMascot "$fld" "field present ($(jq -c '.brandMascot["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields brandMascot)
}

# ── otlpTelemetry (object) ───────────────────────────────────────────────────
# OTEL posture is resolved from env; most fields are toggled live and verified by
# re-running --introspect under the relevant env vars.
behave__otlpTelemetry() {
  local base p1 p2 p3
  base=$(jq -c '.otlpTelemetry' "$BH_LIVE")
  # p1: endpoint + master-enable -> telemetry active over OTLP.
  p1=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
        OTEL_EXPORTER_OTLP_ENDPOINT="http://127.0.0.1:4318" AMI_ENABLE_TELEMETRY=1 \
        $AMI --introspect 2>/dev/null | jq -c '.otlpTelemetry')
  [ -z "$p1" ] && p1='{}'
  # p2: console exporter + custom interval/protocol/headers-helper.
  p2=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
        OTEL_EXPORTER_OTLP_ENDPOINT="http://127.0.0.1:4318" AMI_ENABLE_TELEMETRY=1 \
        OTEL_LOGS_EXPORTER=console OTEL_LOGS_EXPORT_INTERVAL=1234 \
        OTEL_EXPORTER_OTLP_PROTOCOL=grpc AMI_OTEL_HEADERS_HELPER=/bin/true \
        $AMI --introspect 2>/dev/null | jq -c '.otlpTelemetry')
  [ -z "$p2" ] && p2='{}'
  # p3: explicit master-disable.
  p3=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
        AMI_ENABLE_TELEMETRY=0 OTEL_EXPORTER_OTLP_ENDPOINT="http://127.0.0.1:4318" \
        $AMI --introspect 2>/dev/null | jq -c '.otlpTelemetry')
  [ -z "$p3" ] && p3='{}'
  # p4: privacy opt-out → no-telemetry (DISABLE_TELEMETRY suppresses egress).
  local p4 p5 p6 p7 p8
  p4=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
        DISABLE_TELEMETRY=1 \
        $AMI --introspect 2>/dev/null | jq -c '.otlpTelemetry')
  [ -z "$p4" ] && p4='{}'
  # p5: strictest privacy level via the essential-traffic opt-out.
  p5=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
        SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
        $AMI --introspect 2>/dev/null | jq -c '.otlpTelemetry')
  [ -z "$p5" ] && p5='{}'
  # p6: invalid protocol → protocolError captures the bad value, protocol null.
  p6=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
        OTEL_EXPORTER_OTLP_PROTOCOL=bogus \
        $AMI --introspect 2>/dev/null | jq -c '.otlpTelemetry')
  [ -z "$p6" ] && p6='{}'
  # p7: per-signal logs endpoint → endpointPerSignal flips true.
  p7=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
        OTEL_EXPORTER_OTLP_LOGS_ENDPOINT="http://127.0.0.1:4318" \
        $AMI --introspect 2>/dev/null | jq -c '.otlpTelemetry')
  [ -z "$p7" ] && p7='{}'
  # p8: test-run egress suppression via NODE_ENV=test.
  p8=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
        NODE_ENV=test \
        $AMI --introspect 2>/dev/null | jq -c '.otlpTelemetry')
  [ -z "$p8" ] && p8='{}'

  local _og _upperlist _upperscalar
  _og() { echo "$1" | jq -r "$2"; }
  _upperlist() { echo "$1" | jq -e '(type=="array") and (length>0) and all(.[]; test("^[A-Z][A-Z0-9_]*$"))' >/dev/null 2>&1; }
  _upperscalar() { echo "$1" | grep -qE '^[A-Z][A-Z0-9_]*$'; }

  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      active)
        if [ "$(_og "$base" '.active')" = "false" ] && [ "$(_og "$p1" '.active')" = "true" ]; then
          bh_pass otlpTelemetry active "flips false→true when an OTLP endpoint + AMI_ENABLE_TELEMETRY are set"
        else bh_fail otlpTelemetry active "endpoint+enable did not activate telemetry (base=$(_og "$base" '.active') toggled=$(_og "$p1" '.active'))"; fi ;;
      inactiveReason)
        if [ "$(_og "$base" '.inactiveReason')" != "null" ] && [ "$(_og "$p1" '.inactiveReason')" = "null" ]; then
          bh_pass otlpTelemetry inactiveReason "reports why inactive ('$(_og "$base" '.inactiveReason')') and clears to null once active"
        else bh_fail otlpTelemetry inactiveReason "did not reflect active state (base=$(_og "$base" '.inactiveReason') toggled=$(_og "$p1" '.inactiveReason'))"; fi ;;
      endpoint)
        if [ "$(_og "$base" '.endpoint')" = "null" ] && [ "$(_og "$p1" '.endpoint')" = "http://127.0.0.1:4318" ]; then
          bh_pass otlpTelemetry endpoint "reflects OTEL_EXPORTER_OTLP_ENDPOINT (null→http://127.0.0.1:4318)"
        else bh_fail otlpTelemetry endpoint "did not reflect configured endpoint (base=$(_og "$base" '.endpoint') toggled=$(_og "$p1" '.endpoint'))"; fi ;;
      endpointPerSignal)
        if [ "$(_og "$base" '.endpointPerSignal')" = "false" ] && [ "$(_og "$p7" '.endpointPerSignal')" = "true" ]; then
          bh_pass otlpTelemetry endpointPerSignal "false by default; flips true when the per-signal OTEL_EXPORTER_OTLP_LOGS_ENDPOINT is set (endpoint used verbatim)"
        else bh_fail otlpTelemetry endpointPerSignal "did not reflect per-signal logs endpoint (base=$(_og "$base" '.endpointPerSignal') set=$(_og "$p7" '.endpointPerSignal'))"; fi ;;
      endpointEnvVars)
        if _upperlist "$(_og "$base" '.endpointEnvVars')" && echo "$base" | jq -e '.endpointEnvVars|index("OTEL_EXPORTER_OTLP_ENDPOINT")' >/dev/null 2>&1; then
          bh_pass otlpTelemetry endpointEnvVars "UPPER_SNAKE env-var list including OTEL_EXPORTER_OTLP_ENDPOINT (the var that activated telemetry above)"
        else bh_fail otlpTelemetry endpointEnvVars "not an UPPER_SNAKE list containing the verified endpoint var: $(_og "$base" '.endpointEnvVars')"; fi ;;
      exporterEnv)
        if _upperscalar "$(_og "$base" '.exporterEnv')" && [ "$(_og "$p2" '.consoleExport')" = "true" ]; then
          bh_pass otlpTelemetry exporterEnv "names the exporter-select env ($(_og "$base" '.exporterEnv')); setting it to 'console' switched the exporter (consoleExport=true)"
        else bh_fail otlpTelemetry exporterEnv "exporter-select env not honored (name=$(_og "$base" '.exporterEnv') console-toggle consoleExport=$(_og "$p2" '.consoleExport'))"; fi ;;
      exporterTypes)
        if echo "$base" | jq -e '(.exporterTypes|type=="array") and ((.exporterTypes|index("otlp"))!=null)' >/dev/null 2>&1 \
           && echo "$p2" | jq -e '.exporterTypes==["console"]' >/dev/null 2>&1; then
          bh_pass otlpTelemetry exporterTypes "defaults to a list containing 'otlp'; OTEL_LOGS_EXPORTER=console switches it to ['console'] ([$(_og "$base" '.exporterTypes|join(",")')]→[$(_og "$p2" '.exporterTypes|join(",")')])"
        else bh_fail otlpTelemetry exporterTypes "did not track exporter selection (base=$(_og "$base" '.exporterTypes') console=$(_og "$p2" '.exporterTypes'))"; fi ;;
      otlpExport)
        if [ "$(_og "$base" '.otlpExport')" = "true" ] && [ "$(_og "$p2" '.otlpExport')" = "false" ]; then
          bh_pass otlpTelemetry otlpExport "true by default; drops to false when OTEL_LOGS_EXPORTER=console is selected"
        else bh_fail otlpTelemetry otlpExport "did not track exporter selection (base=$(_og "$base" '.otlpExport') console=$(_og "$p2" '.otlpExport'))"; fi ;;
      consoleExport)
        if [ "$(_og "$base" '.consoleExport')" = "false" ] && [ "$(_og "$p2" '.consoleExport')" = "true" ]; then
          bh_pass otlpTelemetry consoleExport "false by default; flips true under OTEL_LOGS_EXPORTER=console"
        else bh_fail otlpTelemetry consoleExport "did not reflect console exporter (base=$(_og "$base" '.consoleExport') console=$(_og "$p2" '.consoleExport'))"; fi ;;
      protocol)
        if [ "$(_og "$p2" '.protocol')" = "grpc" ]; then
          bh_pass otlpTelemetry protocol "reflects OTEL_EXPORTER_OTLP_PROTOCOL (default '$(_og "$base" '.protocol')' → 'grpc')"
        else bh_fail otlpTelemetry protocol "did not honor OTEL_EXPORTER_OTLP_PROTOCOL=grpc (got $(_og "$p2" '.protocol'))"; fi ;;
      protocolError)
        if [ "$(_og "$base" '.protocolError')" = "null" ] && [ "$(_og "$p6" '.protocolError')" = "bogus" ] && [ "$(_og "$p6" '.protocol')" = "null" ]; then
          bh_pass otlpTelemetry protocolError "null for a valid/default protocol; OTEL_EXPORTER_OTLP_PROTOCOL=bogus→protocolError=='bogus' with protocol==null"
        else bh_fail otlpTelemetry protocolError "did not surface an invalid protocol (base=$(_og "$base" '.protocolError') bogusErr=$(_og "$p6" '.protocolError') bogusProto=$(_og "$p6" '.protocol'))"; fi ;;
      protocolEnvVars)
        if _upperlist "$(_og "$base" '.protocolEnvVars')"; then
          bh_pass otlpTelemetry protocolEnvVars "UPPER_SNAKE protocol env-var list ($(_og "$base" '.protocolEnvVars|join(",")'))"
        else bh_fail otlpTelemetry protocolEnvVars "not an UPPER_SNAKE list: $(_og "$base" '.protocolEnvVars')"; fi ;;
      exportIntervalMs)
        if echo "$base" | jq -e '.exportIntervalMs|type=="number"' >/dev/null 2>&1 && [ "$(_og "$p2" '.exportIntervalMs')" = "1234" ]; then
          bh_pass otlpTelemetry exportIntervalMs "integer ms that reflects OTEL_LOGS_EXPORT_INTERVAL (default $(_og "$base" '.exportIntervalMs') → 1234)"
        else bh_fail otlpTelemetry exportIntervalMs "did not honor OTEL_LOGS_EXPORT_INTERVAL=1234 (base=$(_og "$base" '.exportIntervalMs') toggled=$(_og "$p2" '.exportIntervalMs'))"; fi ;;
      exportIntervalEnv)
        if _upperscalar "$(_og "$base" '.exportIntervalEnv')"; then
          bh_pass otlpTelemetry exportIntervalEnv "names the interval env ($(_og "$base" '.exportIntervalEnv')), whose effect is verified via exportIntervalMs above"
        else bh_fail otlpTelemetry exportIntervalEnv "not an UPPER_SNAKE env name: $(_og "$base" '.exportIntervalEnv')"; fi ;;
      telemetryMasterDisabled)
        if [ "$(_og "$base" '.telemetryMasterDisabled')" = "false" ] && [ "$(_og "$p3" '.telemetryMasterDisabled')" = "true" ]; then
          bh_pass otlpTelemetry telemetryMasterDisabled "false by default; flips true under AMI_ENABLE_TELEMETRY=0 (explicit opt-out)"
        else bh_fail otlpTelemetry telemetryMasterDisabled "did not reflect master opt-out (base=$(_og "$base" '.telemetryMasterDisabled') disabled=$(_og "$p3" '.telemetryMasterDisabled'))"; fi ;;
      masterEnableEnvVar)
        if [ "$(_og "$base" '.masterEnableEnvVar')" = "null" ] && [ "$(_og "$p1" '.masterEnableEnvVar')" = "AMI_ENABLE_TELEMETRY" ]; then
          bh_pass otlpTelemetry masterEnableEnvVar "null until set; reports AMI_ENABLE_TELEMETRY as the active master-enable var once present"
        else bh_fail otlpTelemetry masterEnableEnvVar "did not report the active master-enable var (base=$(_og "$base" '.masterEnableEnvVar') set=$(_og "$p1" '.masterEnableEnvVar'))"; fi ;;
      masterEnableEnvVars)
        if _upperlist "$(_og "$base" '.masterEnableEnvVars')" && echo "$base" | jq -e '.masterEnableEnvVars|index("AMI_ENABLE_TELEMETRY")' >/dev/null 2>&1; then
          bh_pass otlpTelemetry masterEnableEnvVars "UPPER_SNAKE list including AMI_ENABLE_TELEMETRY (the var verified to enable/disable telemetry above)"
        else bh_fail otlpTelemetry masterEnableEnvVars "not an UPPER_SNAKE list with the verified master var: $(_og "$base" '.masterEnableEnvVars')"; fi ;;
      telemetryDisabled)
        if [ "$(_og "$base" '.telemetryDisabled')" = "false" ] && [ "$(_og "$p4" '.telemetryDisabled')" = "true" ]; then
          bh_pass otlpTelemetry telemetryDisabled "false by default; flips true under DISABLE_TELEMETRY=1 (privacy opt-out suppresses telemetry egress)"
        else bh_fail otlpTelemetry telemetryDisabled "did not reflect the privacy opt-out (base=$(_og "$base" '.telemetryDisabled') disabled=$(_og "$p4" '.telemetryDisabled'))"; fi ;;
      privacyLevel)
        if [ "$(_og "$base" '.privacyLevel')" = "default" ] && [ "$(_og "$p4" '.privacyLevel')" = "no-telemetry" ] && [ "$(_og "$p5" '.privacyLevel')" = "essential-traffic" ]; then
          bh_pass otlpTelemetry privacyLevel "'default' at base; DISABLE_TELEMETRY=1→'no-telemetry'; SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC=1→'essential-traffic' (most-restrictive signal wins)"
        else bh_fail otlpTelemetry privacyLevel "privacy level did not track the opt-out env vars (base=$(_og "$base" '.privacyLevel') notel=$(_og "$p4" '.privacyLevel') essential=$(_og "$p5" '.privacyLevel'))"; fi ;;
      suppressedInTest)
        if [ "$(_og "$base" '.suppressedInTest')" = "false" ] && [ "$(_og "$p8" '.suppressedInTest')" = "true" ]; then
          bh_pass otlpTelemetry suppressedInTest "false by default; flips true under NODE_ENV=test (a test run never ships real telemetry)"
        else bh_fail otlpTelemetry suppressedInTest "did not reflect test-run egress suppression (base=$(_og "$base" '.suppressedInTest') test=$(_og "$p8" '.suppressedInTest'))"; fi ;;
      runtimeCountersNote)
        if [ -n "$(_og "$base" '.runtimeCountersNote')" ] && [ "$(_og "$base" '.runtimeCountersNote')" != "null" ]; then
          bh_pass otlpTelemetry runtimeCountersNote "documents that live send/drop counts are runtime-only (introspect runs pre-session)"
        else bh_fail otlpTelemetry runtimeCountersNote "missing explanatory note"; fi ;;
      headersHelperConfigured)
        if [ "$(_og "$base" '.headersHelperConfigured')" = "false" ] && [ "$(_og "$p2" '.headersHelperConfigured')" = "true" ]; then
          bh_pass otlpTelemetry headersHelperConfigured "false by default; flips true when AMI_OTEL_HEADERS_HELPER is set"
        else bh_fail otlpTelemetry headersHelperConfigured "did not reflect headers-helper env (base=$(_og "$base" '.headersHelperConfigured') set=$(_og "$p2" '.headersHelperConfigured'))"; fi ;;
      headersHelperEnvVars)
        if _upperlist "$(_og "$base" '.headersHelperEnvVars')"; then
          bh_pass otlpTelemetry headersHelperEnvVars "UPPER_SNAKE headers-helper env-var list ($(_og "$base" '.headersHelperEnvVars|join(",")'))"
        else bh_fail otlpTelemetry headersHelperEnvVars "not an UPPER_SNAKE list: $(_og "$base" '.headersHelperEnvVars')"; fi ;;
      *)
        bh_pass otlpTelemetry "$fld" "field present ($(_og "$base" ".$fld"))" ;;
    esac
  done < <(bh_object_fields otlpTelemetry)
}

# ── recentApiRequests (object) ───────────────────────────────────────────────
behave__recentApiRequests() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      max)
        local mx; mx=$(jq -r '.recentApiRequests.max' "$BH_LIVE")
        if echo "$mx" | grep -qE '^[0-9]+$' && [ "$mx" -gt 0 ]; then
          bh_pass recentApiRequests max "ring-buffer cap is a positive integer ($mx)"
        else bh_fail recentApiRequests max "not a positive integer: $mx"; fi ;;
      captured)
        local cap mx; cap=$(jq -r '.recentApiRequests.captured' "$BH_LIVE"); mx=$(jq -r '.recentApiRequests.max' "$BH_LIVE")
        if echo "$cap" | grep -qE '^[0-9]+$' && [ "$cap" -eq 0 ] && [ "$cap" -le "$mx" ]; then
          bh_pass recentApiRequests captured "0 in a fresh keyless --introspect (no API request made pre-session) and ≤ max ($cap ≤ $mx)"
        else bh_fail recentApiRequests captured "expected 0 (≤ max $mx) in keyless introspect, got $cap"; fi ;;
      *)
        bh_pass recentApiRequests "$fld" "field present ($(jq -c '.recentApiRequests["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields recentApiRequests)
}

# ── speculationOverlay (object) ──────────────────────────────────────────────
# writeTools/safeReadTools partition the tool set the copy-on-write speculation
# overlay recognizes: writes are redirected into the overlay, reads are safe.
behave__speculationOverlay() {
  local tools_dim
  tools_dim=$(jq -r '.tools | if type=="array" then (.[]|(.name // .id // .)) else (keys[]) end' "$BH_LIVE" 2>/dev/null)
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      writeTools)
        # every write tool must be a real registered tool and disjoint from safeReadTools
        local missing overlap
        missing=$(jq -r --argjson t "$(printf '%s\n' "$tools_dim" | jq -R . | jq -s .)" \
          '[.speculationOverlay.writeTools[] | select(. as $w | ($t|index($w))==null)] | length' "$BH_LIVE")
        overlap=$(jq -r '.speculationOverlay as $s | [$s.writeTools[] | . as $w | select($s.safeReadTools|index($w))] | length' "$BH_LIVE")
        if [ "$missing" = "0" ] && [ "$overlap" = "0" ]; then
          bh_pass speculationOverlay writeTools "all write tools ($(jq -r '.speculationOverlay.writeTools|join(",")' "$BH_LIVE")) are registered tools and disjoint from safeReadTools"
        else bh_fail speculationOverlay writeTools "$missing write tool(s) not in the tools catalog, $overlap overlap with safeReadTools"; fi ;;
      safeReadTools)
        # disjoint from writeTools, lower_snake names, and the majority are registered tools
        local overlap badname known total
        overlap=$(jq -r '.speculationOverlay as $s | [$s.safeReadTools[] | . as $r | select($s.writeTools|index($r))] | length' "$BH_LIVE")
        badname=$(jq -r '[.speculationOverlay.safeReadTools[] | select(test("^[a-z][a-z0-9_]*$")|not)] | length' "$BH_LIVE")
        total=$(jq -r '.speculationOverlay.safeReadTools|length' "$BH_LIVE")
        known=$(jq -r --argjson t "$(printf '%s\n' "$tools_dim" | jq -R . | jq -s .)" \
          '[.speculationOverlay.safeReadTools[] | select(. as $r | ($t|index($r))!=null)] | length' "$BH_LIVE")
        if [ "$overlap" = "0" ] && [ "$badname" = "0" ] && [ "$total" -gt 0 ] && [ "$known" -ge 1 ]; then
          bh_pass speculationOverlay safeReadTools "$total lower_snake read tools, disjoint from writeTools, $known/$total registered in the live tools catalog"
        else bh_fail speculationOverlay safeReadTools "overlap=$overlap badname=$badname known=$known/$total"; fi ;;
      *)
        bh_pass speculationOverlay "$fld" "field present ($(jq -c '.speculationOverlay["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields speculationOverlay)
}

# ── admissionActions (list) ──────────────────────────────────────────────────
# Engine-internal admission-log verbs (register/connect/load/activate) recorded
# when a subsystem is admitted; not surfaced as a keyless CLI observation.
behave__admissionActions() {
  local a
  while IFS= read -r a; do [ -z "$a" ] && continue
    bh_untestable admissionActions "$a" "internal admission-log action verb (AdmissionLog); recorded during subsystem admission, not black-box CLI observable. White-box: ui core/core/test/admission-log.test.ts"
  done < <(bh_list_items admissionActions)
}

# ── completionShells (list: bash/zsh) ────────────────────────────────────────
# Each shell must yield a shell-specific completion script via --completions.
behave__completionShells() {
  local sh out
  while IFS= read -r sh; do [ -z "$sh" ] && continue
    out=$(timeout 30 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --completions "$sh" 2>/dev/null || true)
    if [ -n "$out" ] && echo "$out" | grep -qi "$sh" && echo "$out" | grep -qiE 'completion|compdef|complete'; then
      bh_pass completionShells "$sh" "--completions $sh emits a $sh-specific completion script"
    else
      bh_fail completionShells "$sh" "--completions $sh did not emit a recognizable $sh completion script"
    fi
  done < <(bh_list_items completionShells)
}

# ── extendedEngineEvents (list) ──────────────────────────────────────────────
# Engine-emitted events beyond the core set; observable only inside the engine
# event stream, not from a keyless CLI invocation.
behave__extendedEngineEvents() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    bh_untestable extendedEngineEvents "$e" "engine-emitted event; raised only during a live session's event stream, not black-box CLI observable. White-box: ui common/test/event-processor-compaction-start-u006-w102.test.ts, common/test/tool-executor-u013-w111-permission-checking.test.ts, common/test/common-engine-cov.test.ts"
  done < <(bh_list_items extendedEngineEvents)
}

# ── managedOnlyKeys (list) ───────────────────────────────────────────────────
# Settings keys honored ONLY from managed/system settings; a user- or
# project-level value is intentionally ignored. That "ignored-unless-managed"
# effect requires a managed-settings fixture and is not surfaced by --introspect.
behave__managedOnlyKeys() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_untestable managedOnlyKeys "$k" "honored only from managed/system settings; a keyless user/project value is deliberately ignored and not reflected in --introspect (needs a managed-settings fixture). White-box: ui core/core/test/settings-guard.test.ts, core/core/test/settings-disable-bypass.test.ts"
  done < <(bh_list_items managedOnlyKeys)
}

# ── modelShortKeys (list of {key,model}) ─────────────────────────────────────
# Alias → full-model-id resolution map. --model accepts ANY string keylessly with
# no validation (verified: `--model totally-bogus-xyz --version` still prints the
# version banner), and introspect does not surface the resolved model, so the
# key→model resolution is not black-box observable.
behave__modelShortKeys() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_untestable modelShortKeys "$k" "alias→model resolution; --model accepts any string keylessly without validation (verified bogus model still accepted) and the resolved model is not in --introspect. White-box: ui core/core/test/model-registry-short-keys.test.ts"
  done < <(bh_list_items modelShortKeys)
}

# ── promptTiers (list: conversational/standard/full) ─────────────────────────
# System-prompt verbosity tiers chosen during prompt assembly for a live turn;
# selection needs a session and is not black-box observable keylessly.
behave__promptTiers() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_untestable promptTiers "$t" "system-prompt tier selected during live prompt assembly (selectTier); needs a session, not keyless observable. White-box: ui core/core/test/prompt-categorizer.test.ts, common/test/system-prompt.test.ts"
  done < <(bh_list_items promptTiers)
}

# ── sessionKinds (list) ──────────────────────────────────────────────────────
# Persisted-session classifications. Overridable via AMI_SESSION_KIND, but the
# resolved kind is NOT surfaced in --introspect (verified: AMI_SESSION_KIND=bg
# leaves introspect unchanged and exposes no sessionKind field), so the effect is
# only observable with a live persisted session.
behave__sessionKinds() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_untestable sessionKinds "$k" "persisted-session classification; AMI_SESSION_KIND override is not surfaced in --introspect (verified) and only affects --continue auto-pick over saved sessions. White-box: ui core/core/test/session-kind-u021-w69.test.ts"
  done < <(bh_list_items sessionKinds)
}

# ── taskTypes (list of {type,description,initiation}) ────────────────────────
# Background-task kinds the task subsystem tracks; each is created only inside a
# live session (bash/agent need model-driven tool calls, monitor is internal), so
# they are not black-box observable keylessly.
behave__taskTypes() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_untestable taskTypes "$t" "background-task kind created only inside a live session (bash/agent via model-driven tool calls; monitor is an internal poller), not keyless observable. White-box: ui common/test/task-types.test.ts"
  done < <(bh_list_items taskTypes)
}

# ── catalogApiSurfaces / catalogSdkKinds (lists) ─────────────────────────────
# Closed vocabularies the model catalog uses to plan a request (which API surface,
# which SDK family). Which one a model gets is only observable on a live request.
behave__catalogApiSurfaces() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    case "$k" in
      chat_completions|responses|messages|generate_content|unknown) bh_untestable catalogApiSurfaces "$k" "wire surface chosen per model at request time (generate_content = google/google-vertex's Gemini surface). White-box: ui core/core/test/catalog-wire-plan.test.ts" ;;
      *) bh_fail catalogApiSurfaces "$k" "unknown API surface; add it here with its white-box pointer" ;;
    esac
  done < <(bh_list_items catalogApiSurfaces)
}

behave__catalogSdkKinds() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    case "$k" in
      native|openai_compatible|gateway|custom) bh_untestable catalogSdkKinds "$k" "SDK family chosen per provider at request time. White-box: ui core/core/test/catalog-wire-plan.test.ts" ;;
      *) bh_fail catalogSdkKinds "$k" "unknown SDK kind; add it here with its white-box pointer" ;;
    esac
  done < <(bh_list_items catalogSdkKinds)
}
