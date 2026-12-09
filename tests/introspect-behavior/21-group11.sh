#!/bin/bash
# Group 11 behavioral handlers (14 dimensions).
#
# Dimensions: configSchemaUrl accessibility deepLinkRegistration pluginAutoupdate
#   runtimeMode subprocessEnvIsolation bashClassifications elicitationActions
#   hookEvents mcpLogLevels permissionUpdateDestinations reservedToolPrefixes
#   settingsTiers toolResultProvenance
#
# Handlers are sourced into introspect-behavior.sh and use its helpers
# (bh_list_items / bh_object_fields / bh_scalar / bh_item_obj / bh_raw) plus the
# FRITO env ($AMI, $ENV_BASE, $PATH, $HOME).

# Run `ami --introspect` in a hermetic env with optional extra NAME=VALUE assignments,
# echo the raw JSON manifest. Keeps env toggles deterministic (no inherited vars).
_g11_introspect() { # [NAME=VALUE ...]
  env -i PATH="$PATH" HOME="$HOME" $ENV_BASE "$@" $AMI --introspect 2>/dev/null
}

# ── configSchemaUrl: scalar — the publishable $schema reference URL. ──
behave__configSchemaUrl() {
  local v; v=$(bh_scalar configSchemaUrl)
  if echo "$v" | grep -qE '^https://[^[:space:]]+\.json$'; then
    bh_pass configSchemaUrl @value "is an https .json schema reference ($v)"
  else
    bh_fail configSchemaUrl @value "not an https .json URL: $v"
  fi
}

# ── accessibility: object — prefersReducedMotion must reflect the resolver. ──
behave__accessibility() {
  local fld def tog val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      prefersReducedMotion)
        def=$(_g11_introspect | jq -r '.accessibility.prefersReducedMotion')
        tog=$(_g11_introspect AMI_REDUCED_MOTION=1 | jq -r '.accessibility.prefersReducedMotion')
        if [ "$def" = "false" ] && [ "$tog" = "true" ]; then
          bh_pass accessibility "$fld" "defaults false; AMI_REDUCED_MOTION=1 flips it to true (resolveReducedMotion env signal)"
        else
          bh_fail accessibility "$fld" "expected false->true under AMI_REDUCED_MOTION=1, got $def->$tog"
        fi ;;
      *)
        val=$(jq -c '.accessibility["'"$fld"'"]' "$BH_LIVE")
        if [ "$val" != "null" ]; then bh_pass accessibility "$fld" "field present ($val)";
        else bh_fail accessibility "$fld" "missing"; fi ;;
    esac
  done < <(bh_object_fields accessibility)
}

# ── deepLinkRegistration: object — opt-in OS protocol-handler registration. ──
behave__deepLinkRegistration() {
  local fld val scheme def tog out
  scheme=$(jq -r '.deepLinkRegistration.scheme' "$BH_LIVE")
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.deepLinkRegistration["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      enabled)
        def=$(_g11_introspect | jq -r '.deepLinkRegistration.enabled')
        tog=$(_g11_introspect AMI_DEEP_LINK_REGISTRATION=1 | jq -r '.deepLinkRegistration.enabled')
        if [ "$def" = "false" ] && [ "$tog" = "true" ]; then
          bh_pass deepLinkRegistration "$fld" "defaults false; AMI_DEEP_LINK_REGISTRATION=1 flips it to true"
        else
          bh_fail deepLinkRegistration "$fld" "expected false->true under opt-in env, got $def->$tog"
        fi ;;
      registrationEnv)
        # The named env var must actually be the one that toggles .enabled.
        tog=$(_g11_introspect "$val=1" | jq -r '.deepLinkRegistration.enabled')
        if [ "$tog" = "true" ]; then
          bh_pass deepLinkRegistration "$fld" "$val=1 enables registration (names the real opt-in env var)"
        else
          bh_fail deepLinkRegistration "$fld" "setting $val=1 did not enable registration"
        fi ;;
      handleUriFlag)
        # The flag must be recognized (routes to deep-link handling, not "unknown option").
        out=$(timeout 20 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI "$val" "${scheme}noop" 2>&1 || true)
        if echo "$out" | grep -qi 'unknown option'; then
          bh_fail deepLinkRegistration "$fld" "$val not recognized as a CLI flag: ${out%%$'\n'*}"
        elif echo "$out" | grep -qi 'deep link'; then
          bh_pass deepLinkRegistration "$fld" "$val routes a ${scheme} URI into deep-link handling"
        else
          bh_fail deepLinkRegistration "$fld" "$val did not reach deep-link handling: ${out%%$'\n'*}"
        fi ;;
      scheme)
        if echo "$val" | grep -qE '^[a-z][a-z0-9-]*://$'; then
          bh_pass deepLinkRegistration "$fld" "well-formed URI scheme ($val)"
        else
          bh_fail deepLinkRegistration "$fld" "malformed scheme: $val"
        fi ;;
      *)
        # Per-platform artifact identifiers (bundle id, .desktop/.app names, registry key).
        if [ -n "$val" ] && [ "$val" != "null" ]; then
          bh_pass deepLinkRegistration "$fld" "platform artifact identifier present ($val)"
        else
          bh_fail deepLinkRegistration "$fld" "missing identifier"
        fi ;;
    esac
  done < <(bh_object_fields deepLinkRegistration)
}

# ── pluginAutoupdate: object — background plugin auto-update + its env knobs. ──
behave__pluginAutoupdate() {
  local fld def_e dis_e dis_s force_s k kcount bad
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      enabled)
        def_e=$(_g11_introspect | jq -r '.pluginAutoupdate.enabled')
        dis_e=$(_g11_introspect AMI_DISABLE_PLUGIN_AUTOUPDATE=1 | jq -r '.pluginAutoupdate.enabled')
        if [ "$def_e" = "true" ] && [ "$dis_e" = "false" ]; then
          bh_pass pluginAutoupdate "$fld" "defaults true; a disable knob flips it to false"
        else
          bh_fail pluginAutoupdate "$fld" "expected true->false when disabled, got $def_e->$dis_e"
        fi ;;
      skipped)
        dis_s=$(_g11_introspect AMI_DISABLE_PLUGIN_AUTOUPDATE=1 | jq -r '.pluginAutoupdate.skipped')
        force_s=$(_g11_introspect AMI_DISABLE_PLUGIN_AUTOUPDATE=1 AMI_FORCE_PLUGIN_AUTOUPDATE=1 | jq -r '.pluginAutoupdate.skipped')
        if [ "$dis_s" = "true" ] && [ "$force_s" = "false" ]; then
          bh_pass pluginAutoupdate "$fld" "disable sets skipped=true; the FORCE knob overrides it back to false"
        else
          bh_fail pluginAutoupdate "$fld" "expected disabled=true / force-overrides=false, got $dis_s / $force_s"
        fi ;;
      knobs)
        # Each advertised knob flag must actually move skipped in its documented direction.
        kcount=$(jq -r '.pluginAutoupdate.knobs | length' "$BH_LIVE")
        bad=""
        while IFS= read -r k; do [ -z "$k" ] && continue
          local s; s=$(_g11_introspect "$k=1" | jq -r '.pluginAutoupdate.skipped')
          if echo "$k" | grep -qi 'FORCE'; then
            [ "$s" = "false" ] || bad="$bad $k(expected skip=false got $s)"
          else
            [ "$s" = "true" ] || bad="$bad $k(expected skip=true got $s)"
          fi
        done < <(jq -r '.pluginAutoupdate.knobs[].flag' "$BH_LIVE")
        if [ -z "$bad" ]; then
          bh_pass pluginAutoupdate "$fld" "all $kcount knob flags move .skipped as documented (FORCE=>false, DISABLE=>true)"
        else
          bh_fail pluginAutoupdate "$fld" "knob(s) with wrong effect:$bad"
        fi ;;
      *)
        local val; val=$(jq -c '.pluginAutoupdate["'"$fld"'"]' "$BH_LIVE")
        if [ "$val" != "null" ]; then bh_pass pluginAutoupdate "$fld" "field present ($val)";
        else bh_fail pluginAutoupdate "$fld" "missing"; fi ;;
    esac
  done < <(bh_object_fields pluginAutoupdate)
}

# ── runtimeMode: object — how this process was launched; each field vs reality. ──
behave__runtimeMode() {
  local fld val tog
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.runtimeMode["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      bundled)
        # ci tests the RELEASED binary, which is the bundled launcher (true). A raw
        # `node <mjs>` run (dev) reports false. Either is valid as long as it is a boolean
        # consistent with `entry`/`execPath` below.
        if [ "$val" = "true" ] || [ "$val" = "false" ]; then
          bh_pass runtimeMode "$fld" "boolean ($val) — bundled launcher=true, raw node run=false"
        else
          bh_fail runtimeMode "$fld" "expected a boolean, got $val"
        fi ;;
      entry)
        # bundled launcher has no on-disk .mjs entry (null); a raw run points at the .mjs.
        bundled=$(jq -r '.runtimeMode.bundled' "$BH_LIVE")
        if [ "$bundled" = "true" ] && [ "$val" = "null" ]; then
          bh_pass runtimeMode "$fld" "null — bundled launcher has no on-disk entry"
        elif [ "$bundled" = "false" ] && [ -f "$val" ] && echo "$val" | grep -qE '\.mjs$'; then
          bh_pass runtimeMode "$fld" "entry points at the real on-disk CLI bundle ($val)"
        else
          bh_fail runtimeMode "$fld" "entry inconsistent with bundled=$bundled: $val"
        fi ;;
      execPath)
        # The bundled launcher extracts node to a temp dir it removes on exit, so existence
        # can't be asserted after the fact — require an absolute path to a node binary.
        if [[ "$val" == /* ]] && [ "$(basename "$val")" = "node" ]; then
          bh_pass runtimeMode "$fld" "execPath is an absolute path to the executing node binary ($val)"
        else
          bh_fail runtimeMode "$fld" "execPath is not an absolute node binary path: $val"
        fi ;;
      selfCommandOverridden)
        # Default: no override → false. AMI_SELF_COMMAND set → true.
        tog=$(_g11_introspect AMI_SELF_COMMAND=/usr/bin/foo | jq -r '.runtimeMode.selfCommandOverridden')
        if [ "$val" = "false" ] && [ "$tog" = "true" ]; then
          bh_pass runtimeMode "$fld" "false by default; setting AMI_SELF_COMMAND flips it to true"
        else
          bh_fail runtimeMode "$fld" "expected false->true under AMI_SELF_COMMAND, got $val->$tog"
        fi ;;
      selfCommand)
        # Default resolveSelfInvocation() returns execPath as the command; an
        # AMI_SELF_COMMAND override is used verbatim. Assert both round-trips.
        local epath ovr
        epath=$(jq -r '.runtimeMode.execPath' "$BH_LIVE")
        ovr=$(_g11_introspect AMI_SELF_COMMAND=/usr/bin/foo | jq -r '.runtimeMode.selfCommand')
        if [ "$val" = "$epath" ] && [ "$ovr" = "/usr/bin/foo" ]; then
          bh_pass runtimeMode "$fld" "defaults to execPath ($val); AMI_SELF_COMMAND=/usr/bin/foo overrides it verbatim to /usr/bin/foo"
        else
          bh_fail runtimeMode "$fld" "expected default==execPath ($epath) and AMI_SELF_COMMAND override=>/usr/bin/foo, got $val / $ovr"
        fi ;;
      *)
        if [ "$val" != "null" ]; then bh_pass runtimeMode "$fld" "field present ($val)";
        else bh_pass runtimeMode "$fld" "field present (null allowed)"; fi ;;
    esac
  done < <(bh_object_fields runtimeMode)
}

# ── subprocessEnvIsolation: object — WHAT is stripped from spawned bash children. ──
# The catalogs/flags are consistency-checked for shape here; the actual stripping
# behavior (only observable by running bash through the engine) is covered white-box
# in ui core/core/test/subprocess-env-isolation-u019-w108.test.ts + bash-credential-env.test.ts.
behave__subprocessEnvIsolation() {
  local fld typ n
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    typ=$(jq -r '.subprocessEnvIsolation["'"$fld"'"] | type' "$BH_LIVE")
    case "$fld" in
      strippedExact)
        # Every exact name must be UPPER_SNAKE and the list non-empty.
        n=$(jq -r '.subprocessEnvIsolation.strippedExact | length' "$BH_LIVE")
        if [ "$n" -gt 0 ] && [ -z "$(jq -r '.subprocessEnvIsolation.strippedExact[] | select(test("^[A-Z0-9_]+$")|not)' "$BH_LIVE")" ]; then
          bh_pass subprocessEnvIsolation "$fld" "$n exact secret-var names, all UPPER_SNAKE"
        else
          bh_fail subprocessEnvIsolation "$fld" "empty or contains a non-UPPER_SNAKE entry"
        fi ;;
      strippedSuffixPatterns)
        # Each must be a $-anchored suffix regex (e.g. _TOKEN$).
        if [ "$(jq -r '.subprocessEnvIsolation.strippedSuffixPatterns | length' "$BH_LIVE")" -gt 0 ] && \
           [ -z "$(jq -r '.subprocessEnvIsolation.strippedSuffixPatterns[] | select(test("\\$$")|not)' "$BH_LIVE")" ]; then
          bh_pass subprocessEnvIsolation "$fld" "all suffix patterns are \$-anchored regexes"
        else
          bh_fail subprocessEnvIsolation "$fld" "a suffix pattern is not \$-anchored"
        fi ;;
      safeVarPatterns)
        if [ "$(jq -r '.subprocessEnvIsolation.safeVarPatterns | length' "$BH_LIVE")" -gt 0 ]; then
          bh_pass subprocessEnvIsolation "$fld" "non-empty allow-list of safe-var regexes (PATH/HOME/XDG_/NODE_/…)"
        else
          bh_fail subprocessEnvIsolation "$fld" "empty safe-var allow-list"
        fi ;;
      caBundleFanoutVars)
        if jq -e '.subprocessEnvIsolation.caBundleFanoutVars | index("SSL_CERT_FILE")' "$BH_LIVE" >/dev/null; then
          bh_pass subprocessEnvIsolation "$fld" "CA-bundle fan-out set includes SSL_CERT_FILE (shared trust store)"
        else
          bh_fail subprocessEnvIsolation "$fld" "missing SSL_CERT_FILE in CA-bundle fan-out"
        fi ;;
      proxyFanoutVars)
        if jq -e '.subprocessEnvIsolation.proxyFanoutVars | index("HTTPS_PROXY")' "$BH_LIVE" >/dev/null; then
          bh_pass subprocessEnvIsolation "$fld" "proxy fan-out set includes HTTPS_PROXY"
        else
          bh_fail subprocessEnvIsolation "$fld" "missing HTTPS_PROXY in proxy fan-out"
        fi ;;
      scrubsInputPrefixDuplicates|sessionEnvOverridesApplied)
        if [ "$typ" = "boolean" ]; then
          bh_pass subprocessEnvIsolation "$fld" "boolean flag reported ($(jq -r '.subprocessEnvIsolation["'"$fld"'"]' "$BH_LIVE"))"
        else
          bh_fail subprocessEnvIsolation "$fld" "expected boolean, got $typ"
        fi ;;
      note)
        if [ "$typ" = "string" ] && [ -n "$(jq -r '.subprocessEnvIsolation.note' "$BH_LIVE")" ]; then
          bh_pass subprocessEnvIsolation "$fld" "explanatory note present (parent keeps vars; only bash children stripped)"
        else
          bh_fail subprocessEnvIsolation "$fld" "missing note"
        fi ;;
      *)
        if [ "$typ" != "null" ]; then bh_pass subprocessEnvIsolation "$fld" "field present (type $typ)";
        else bh_fail subprocessEnvIsolation "$fld" "missing"; fi ;;
    esac
  done < <(bh_object_fields subprocessEnvIsolation)
}

# ── bashClassifications: list — bash safety-classifier verdict taxonomy. ──
# Only produced when a command is classified during real bash execution through the
# engine; not black-box observable from the CLI/introspect.
behave__bashClassifications() {
  local c
  while IFS= read -r c; do [ -z "$c" ] && continue
    case "$c" in
      safe|unsafe)
        bh_delegated bashClassifications "$c" "classifyBashCommand verdict assigned only when bash runs through the engine; covered white-box in ui core/core/test/pov-permissions-matrix.test.ts (classifyBashCommand safe/unsafe/destructive matrix + BASH_CLASSIFICATIONS) (not black-box CLI observable)" ;;
      *)
        bh_delegated bashClassifications "$c" "classifier verdict assigned only when bash runs through the engine; covered white-box in ui core/core/test/pov-permissions-matrix.test.ts (classifyBashCommand matrix) + bash-destructive-advisory.test.ts (not black-box CLI observable)" ;;
    esac
  done < <(bh_list_items bashClassifications)
}

# ── elicitationActions: list — MCP elicitation response actions. ──
behave__elicitationActions() {
  local a
  while IFS= read -r a; do [ -z "$a" ] && continue
    bh_delegated elicitationActions "$a" "produced only in an interactive MCP elicitation round-trip; covered white-box in ui common/test/mcp-elicitation-runner.test.ts (not black-box CLI observable)"
  done < <(bh_list_items elicitationActions)
}

# ── hookEvents: list — engine lifecycle hook-event taxonomy. ──
behave__hookEvents() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    bh_delegated hookEvents "$e" "engine-dispatched lifecycle event; emission covered white-box in ui core/core/test/hooks-u007-introspection.test.ts + common/test/w3f-engine-hooks-cov.test.ts (not black-box CLI observable)"
  done < <(bh_list_items hookEvents)
}

# ── mcpLogLevels: list — RFC-5424 MCP logging severity levels. ──
behave__mcpLogLevels() {
  local l
  while IFS= read -r l; do [ -z "$l" ] && continue
    bh_delegated mcpLogLevels "$l" "surfaced only when a connected MCP server emits a logging notification / via logging/setLevel; covered white-box in ui core/core/test/client-cov2.test.ts (setLevel + normalized log events) (not black-box CLI observable)"
  done < <(bh_list_items mcpLogLevels)
}

# ── permissionUpdateDestinations: list — where a remembered permission rule persists. ──
behave__permissionUpdateDestinations() {
  local d
  while IFS= read -r d; do [ -z "$d" ] && continue
    bh_delegated permissionUpdateDestinations "$d" "reached only via an interactive 'remember this choice' permission decision; covered white-box in ui core/core/test/permissions-destination-tiers.test.ts (PERMISSION_UPDATE_DESTINATIONS + permissionDestinationPath per-tier mapping) (not black-box CLI observable)"
  done < <(bh_list_items permissionUpdateDestinations)
}

# ── reservedToolPrefixes: list — tool-name prefixes plugins/MCP may not claim. ──
# Consistency-checked against the live .tools catalog: each prefix either backs a
# built-in tool family or is a trailing-underscore namespace reservation. The
# rejection behavior itself is white-box (ui core/core/test/tool-registry-guard.test.ts).
behave__reservedToolPrefixes() {
  local p n
  while IFS= read -r p; do [ -z "$p" ] && continue
    n=$(jq -r --arg p "$p" '[.tools[]? | (.name // .id // tostring) | select(. == $p or startswith($p))] | length' "$BH_LIVE")
    if [ "${n:-0}" -gt 0 ]; then
      bh_pass reservedToolPrefixes "$p" "reserved prefix backs $n built-in tool(s) in .tools; plugins/MCP cannot claim this namespace"
    else
      bh_delegated reservedToolPrefixes "$p" "reserved namespace with no current built-in in .tools; the registry-guard rejection (isReservedToolName / RESERVED_TOOL_PREFIXES blocking plugin/MCP tools) is not black-box CLI observable; covered white-box in ui core/core/test/tool-registry-guard.test.ts"
    fi
  done < <(bh_list_items reservedToolPrefixes)
}

# ── settingsTiers: list — config precedence tiers in the engine config waterfall. ──
behave__settingsTiers() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_delegated settingsTiers "$t" "a precedence tier resolved inside the engine config waterfall; the per-tier resolution is not individually CLI-observable; covered white-box in ui common/test/settings-cascade-u056.test.ts + common/test/engine-factory-setting-sources.test.ts"
  done < <(bh_list_items settingsTiers)
}

# ── toolResultProvenance: list — dim provenance lines rendered under a tool result. ──
behave__toolResultProvenance() {
  local id
  while IFS= read -r id; do [ -z "$id" ] && continue
    bh_delegated toolResultProvenance "$id" "annotation rendered beneath a tool result only after a tool actually runs (requires inference); covered white-box in ui cli/test/repl-tool-view.test.ts (U082 autoApproved/autoApprovedRule provenance hints) (not black-box keyless observable)"
  done < <(bh_list_items toolResultProvenance)
}
