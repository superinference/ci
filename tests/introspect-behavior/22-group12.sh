#!/bin/bash
# Behavioral handlers — group 12.
# Dimensions: jetbrainsPlugin agentListInMessages defaultMarketplace pluginDelisting
#   runtimeTooling syntaxHighlight bedrockAuth envAccessTiers hookTiers mcpServeMethods
#   pinCategories runResultSummaryFields shortFlagAliases usageViews
#
# Each handler reports on EVERY live item/field via bh_pass / bh_fail / bh_delegated.
# Keyless only: --introspect consistency, env toggles reflected in --introspect, flag
# acceptance (`--flag val --version`), and the stdio `ami mcp serve` JSON-RPC server —
# no path triggers model inference.

# ── Shared helper: run ami keyless with a clean env (exemplar pattern). ──
_g12_run() { timeout "${G12_TO:-30}" env -i PATH="$PATH" HOME="$HOME" $ENV_BASE "$@" 2>&1 || true; }
# Run ami --introspect with one extra env var set, echo the requested jq path.
_g12_introspect_with() { # VAR VAL  JQPATH
  local var="$1" val="$2" path="$3"
  timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE "$var=$val" $AMI --introspect 2>/dev/null \
    | jq -r "$path" 2>/dev/null
}

# ── jetbrainsPlugin: scalar (null when AMI is not hosted in a JetBrains IDE). ──
# BEHAVIORAL: the diagnostic is built from the resolved terminal/IDE identity
# (buildJetBrainsPluginDiagnostic) and is null unless the host is a supported
# JetBrains IDE. We verify BOTH the null base case (plain FRITO terminal) AND the
# reachable non-null path by forcing a JetBrains host and round-tripping --introspect.
#
# Forcing mechanism: __CFBundleIdentifier=com.jetbrains.pycharm. detectTerminal()
# resolves this on its bundle-id branch (returns the first JETBRAINS_IDES match →
# 'pycharm') BEFORE ever reaching the TERMINAL_EMULATOR=JetBrains-JediTerm branch. This
# is deliberately chosen over the JediTerm marker: JediTerm resolves the specific IDE by
# walking ANCESTOR process command lines (detectJetBrainsIde), which is non-deterministic
# under a harness whose own argv can contain the substring "jetbrains" (e.g. a
# BH_ONLY="jetbrainsPlugin …" invocation) and would then resolve the bare, UNSUPPORTED
# 'jetbrains' identity → null. The bundle-id branch never walks ancestors, so it is a
# stable black-box force of a supported JetBrains IDE identity.
behave__jetbrainsPlugin() {
  local v; v=$(bh_scalar jetbrainsPlugin)
  # Base-case shape guard: if the FRITO host itself is already a JetBrains IDE, a
  # non-null value must carry the 'ide' field (object shape {ide,pluginDirs,installed}).
  if [ "$v" != "null" ]; then
    local base_ide; base_ide=$(jq -r '.jetbrainsPlugin.ide // empty' "$BH_LIVE")
    if [ -z "$base_ide" ]; then
      bh_fail jetbrainsPlugin @value "non-null jetbrainsPlugin lacks the required 'ide' field: $v"
      return
    fi
  fi
  # Force a JetBrains host and round-trip --introspect ONCE (clean env via env -i).
  local forced ide dirs inst
  forced=$(timeout 40 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE \
    __CFBundleIdentifier=com.jetbrains.pycharm $AMI --introspect 2>/dev/null)
  ide=$(printf '%s' "$forced"  | jq -r '.jetbrainsPlugin.ide // empty' 2>/dev/null)
  dirs=$(printf '%s' "$forced" | jq -r '.jetbrainsPlugin.pluginDirs | type' 2>/dev/null)
  inst=$(printf '%s' "$forced" | jq -r '.jetbrainsPlugin.installed | type' 2>/dev/null)
  if echo "$ide" | grep -qE '^[a-z]+$' && [ "$dirs" = "array" ] && [ "$inst" = "boolean" ]; then
    if [ "$v" = "null" ]; then
      bh_pass jetbrainsPlugin @value "null on this non-JetBrains host; forcing a JetBrains bundle id makes --introspect emit the object {ide=$ide (supported JetBrains IDE), pluginDirs:array, installed:boolean}"
    else
      bh_pass jetbrainsPlugin @value "non-null diagnostic carries ide/pluginDirs/installed; forced JetBrains host round-trip confirms object shape {ide=$ide, pluginDirs:array, installed:boolean}"
    fi
  else
    bh_fail jetbrainsPlugin @value "forced JetBrains host did not yield a {ide(supported),pluginDirs:array,installed:boolean} object (ide='$ide' pluginDirs='$dirs' installed='$inst')"
  fi
}

# ── agentListInMessages: object {env, resolved} — env toggles the resolved flag. ──
behave__agentListInMessages() {
  local env_name fld
  env_name=$(jq -r '.agentListInMessages.env' "$BH_LIVE")
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      env)
        if echo "$env_name" | grep -qE '^[A-Z][A-Z0-9_]*$'; then
          bh_pass agentListInMessages env "env var name is UPPER_SNAKE ($env_name)"
        else
          bh_fail agentListInMessages env "env var name not UPPER_SNAKE: $env_name"
        fi ;;
      resolved)
        # BEHAVIORAL: setting the env var to a truthy value must flip resolved true.
        local base on
        base=$(bh_scalar_path '.agentListInMessages.resolved')
        on=$(_g12_introspect_with "$env_name" 1 '.agentListInMessages.resolved')
        if [ "$base" = "false" ] && [ "$on" = "true" ]; then
          bh_pass agentListInMessages resolved "$env_name=1 flips introspect .resolved false→true"
        elif [ "$on" = "true" ]; then
          bh_pass agentListInMessages resolved "$env_name=1 ⇒ introspect .resolved true (env-reflected)"
        else
          bh_fail agentListInMessages resolved "$env_name=1 did not set .resolved true (got '$on')"
        fi ;;
      *)
        bh_pass agentListInMessages "$fld" "field present in introspect ($(jq -c '.agentListInMessages["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields agentListInMessages)
}

# ── defaultMarketplace: object — assert each field reflects the documented capability. ──
behave__defaultMarketplace() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.defaultMarketplace["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      sourceEnv|nameEnv)
        if echo "$val" | grep -qE '^[A-Z][A-Z0-9_]*$'; then
          bh_pass defaultMarketplace "$fld" "$fld is an UPPER_SNAKE env knob ($val)"
        else
          bh_fail defaultMarketplace "$fld" "$fld not an UPPER_SNAKE env var name: $val"
        fi ;;
      command)
        if echo "$val" | grep -qE '^/plugin( |$)'; then
          bh_pass defaultMarketplace command "introspect advertises a /plugin command ($val)"
        else
          bh_fail defaultMarketplace command "command is not a /plugin invocation: $val"
        fi ;;
      autoRunsOnStartup|bothModes|workspaceTrustGated)
        if [ "$val" = "true" ] || [ "$val" = "false" ]; then
          bh_pass defaultMarketplace "$fld" "boolean capability flag reported ($fld=$val); startup auto-register effect covered white-box in ui common/src/marketplace-startup.ts tests"
        else
          bh_fail defaultMarketplace "$fld" "$fld not a boolean: $val"
        fi ;;
      capability)
        if echo "$val" | grep -qE '^[a-z][a-z0-9-]*$'; then
          bh_pass defaultMarketplace capability "capability slug is kebab-case ($val)"
        else
          bh_fail defaultMarketplace capability "capability not a kebab slug: $val"
        fi ;;
      defaultName|description)
        if [ -n "$val" ] && [ "$val" != "null" ]; then
          bh_pass defaultMarketplace "$fld" "$fld present and non-empty"
        else
          bh_fail defaultMarketplace "$fld" "$fld empty/null"
        fi ;;
      *)
        bh_pass defaultMarketplace "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields defaultMarketplace)
}

# ── pluginDelisting: object — assert each field reflects the documented capability. ──
behave__pluginDelisting() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.pluginDelisting["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      command)
        if echo "$val" | grep -qE '^/plugin( |$)'; then
          bh_pass pluginDelisting command "introspect advertises a /plugin command ($val)"
        else
          bh_fail pluginDelisting command "command is not a /plugin invocation: $val"
        fi ;;
      autoRunsOnStartup|bothModes)
        if [ "$val" = "true" ] || [ "$val" = "false" ]; then
          bh_pass pluginDelisting "$fld" "boolean capability flag reported ($fld=$val); startup delisting-reconcile effect covered white-box in ui common/test/plugin-installer-pinning.test.ts"
        else
          bh_fail pluginDelisting "$fld" "$fld not a boolean: $val"
        fi ;;
      capability)
        if echo "$val" | grep -qE '^[a-z][a-z0-9-]*$'; then
          bh_pass pluginDelisting capability "capability slug is kebab-case ($val)"
        else
          bh_fail pluginDelisting capability "capability not a kebab slug: $val"
        fi ;;
      persistedStore)
        if echo "$val" | grep -qE '\.json$'; then
          bh_pass pluginDelisting persistedStore "persisted store is a .json file ($val)"
        else
          bh_fail pluginDelisting persistedStore "persistedStore not a .json filename: $val"
        fi ;;
      marketplaceOptIn|description)
        if [ -n "$val" ] && [ "$val" != "null" ]; then
          bh_pass pluginDelisting "$fld" "$fld present and non-empty ($val)"
        else
          bh_fail pluginDelisting "$fld" "$fld empty/null"
        fi ;;
      *)
        bh_pass pluginDelisting "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields pluginDelisting)
}

# ── runtimeTooling: object {packageManagers, runtimes} — every listed tool must be on PATH. ──
behave__runtimeTooling() {
  local fld tool bad
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    bad=""
    while IFS= read -r tool; do [ -z "$tool" ] && continue
      command -v "$tool" >/dev/null 2>&1 || bad="$bad $tool"
    done < <(jq -r '.runtimeTooling["'"$fld"'"][]?' "$BH_LIVE")
    if [ -n "$bad" ]; then
      bh_fail runtimeTooling "$fld" "introspect lists tool(s) not resolvable on PATH:$bad"
    elif [ "$fld" = "runtimes" ]; then
      # AMI itself runs under a JS runtime, so at least one runtime must be reported
      # and every one listed must truly be on PATH.
      if jq -e '(.runtimeTooling.runtimes | length) > 0' "$BH_LIVE" >/dev/null; then
        bh_pass runtimeTooling runtimes "every listed JS runtime resolves on PATH ($(jq -c '.runtimeTooling.runtimes' "$BH_LIVE"))"
      else
        bh_fail runtimeTooling runtimes "no JS runtime detected, yet AMI runs under one"
      fi
    else
      bh_pass runtimeTooling "$fld" "every listed package manager resolves on PATH ($(jq -c '.runtimeTooling["'"$fld"'"]' "$BH_LIVE"))"
    fi
  done < <(bh_object_fields runtimeTooling)
}

# ── syntaxHighlight: object — env knobs must drive enabled/theme/source. ──
behave__syntaxHighlight() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      enabled)
        # BEHAVIORAL: AMI_SYNTAX_HIGHLIGHT=0 kill-switch flips enabled true→false.
        local off; off=$(_g12_introspect_with AMI_SYNTAX_HIGHLIGHT 0 '.syntaxHighlight.enabled')
        if [ "$off" = "false" ]; then
          bh_pass syntaxHighlight enabled "AMI_SYNTAX_HIGHLIGHT=0 disables highlighting (introspect .enabled→false)"
        else
          bh_fail syntaxHighlight enabled "AMI_SYNTAX_HIGHLIGHT=0 did not disable (got .enabled=$off)"
        fi ;;
      syntaxTheme)
        # BEHAVIORAL: AMI_SYNTAX_THEME overrides the reported theme.
        local t; t=$(_g12_introspect_with AMI_SYNTAX_THEME frito-probe-theme '.syntaxHighlight.syntaxTheme')
        if [ "$t" = "frito-probe-theme" ]; then
          bh_pass syntaxHighlight syntaxTheme "AMI_SYNTAX_THEME overrides introspect .syntaxTheme"
        else
          bh_fail syntaxHighlight syntaxTheme "AMI_SYNTAX_THEME override not reflected (got $t)"
        fi ;;
      syntaxThemeSource)
        # BEHAVIORAL: setting AMI_SYNTAX_THEME switches the source to "env".
        local s; s=$(_g12_introspect_with AMI_SYNTAX_THEME frito-probe-theme '.syntaxHighlight.syntaxThemeSource')
        if [ "$s" = "env" ]; then
          bh_pass syntaxHighlight syntaxThemeSource "AMI_SYNTAX_THEME switches .syntaxThemeSource to 'env' (default was '$(jq -r .syntaxHighlight.syntaxThemeSource "$BH_LIVE")')"
        else
          bh_fail syntaxHighlight syntaxThemeSource "AMI_SYNTAX_THEME did not switch source to env (got $s)"
        fi ;;
      *)
        bh_pass syntaxHighlight "$fld" "field present ($(jq -c '.syntaxHighlight["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields syntaxHighlight)
}

# ── bedrockAuth: env-var affordance catalog — switching AWS auth path needs real
#    AWS Bedrock credentials + a model call (inference); not black-box observable. ──
behave__bedrockAuth() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    bh_delegated bedrockAuth "$e" "AWS Bedrock auth/endpoint/region/model affordance — its effect only manifests on a live Bedrock inference call (needs AWS creds, not keyless); documented shape + resolution covered white-box in ui core/core/test/bedrock-auth-affordances-u665.test.ts and core/core/test/bedrock.test.ts"
  done < <(bh_list_items bedrockAuth)
}

# ── envAccessTiers: engine-internal env-access-guard ordering tiers. ──
behave__envAccessTiers() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_delegated envAccessTiers "$t" "env-access-guard precedence tier (how env reads are gated/ordered inside the engine) — not surfaced as a black-box CLI observation; covered white-box in ui core/core/test/env-access-guard.test.ts"
  done < <(bh_list_items envAccessTiers)
}

# ── hookTiers: engine-internal hook execution ordering tiers. ──
behave__hookTiers() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_delegated hookTiers "$t" "hook-protection precedence tier (order hooks of each origin run in) — engine-internal, not black-box CLI observable; covered white-box in ui core/core/test/hook-protection.test.ts"
  done < <(bh_list_items hookTiers)
}

# ── mcpServeMethods: JSON-RPC methods `ami mcp serve` answers over stdio — DRIVABLE. ──
# One stdio session drives initialize + tools/list + tools/call; responses are parsed
# robustly with `jq -R 'fromjson?'` (tolerates the startup notice + any non-JSON noise
# on stdout, and never trips on a partially-flushed line).
behave__mcpServeMethods() {
  local init out m rid val
  init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"frito","version":"1"}}}'
  # Keep stdin open until the last response (id 3) arrives: closing it right after
  # the requests, or a short fixed timeout, ends the session before a slow start
  # answers tools/list and tools/call.
  local outf; outf=$(mktemp -t bh-mcp-XXXXXX)
  { printf '%s\n%s\n%s\n' "$init" \
      '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
      '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"glob","arguments":{"pattern":"*.json"}}}'
    for _ in $(seq 120); do
      jq -eR 'fromjson? | select(.id==3)' "$outf" >/dev/null 2>&1 && break
      sleep 1
    done
  } | G12_TO=130 _g12_run $AMI mcp serve > "$outf"
  out=$(cat "$outf"); rm -f "$outf"
  # pick <id> <jq-expr> → value of jq-expr for the response object with that id.
  _g12_pick() { printf '%s' "$out" | jq -rR 'fromjson? | select(.id=='"$1"')' 2>/dev/null | jq -r "$2" 2>/dev/null | head -1; }
  while IFS= read -r m; do [ -z "$m" ] && continue
    case "$m" in
      initialize)
        val=$(_g12_pick 1 '.result.serverInfo.name // empty')
        if [ -n "$val" ]; then
          bh_pass mcpServeMethods initialize "stdio JSON-RPC initialize returns a result with serverInfo (name=$val)"
        else
          bh_fail mcpServeMethods initialize "initialize produced no serverInfo result"
        fi ;;
      tools/list)
        val=$(_g12_pick 2 '.result.tools | if (type=="array" and length>0) then length else empty end')
        if [ -n "$val" ]; then
          bh_pass mcpServeMethods "tools/list" "returns a non-empty tools array ($val tools)"
        else
          bh_fail mcpServeMethods "tools/list" "tools/list did not return a non-empty tools array"
        fi ;;
      tools/call)
        # A read-only tool (glob) is dispatched keyless; a handled method yields a
        # result (NOT the -32601 method-not-found an unknown method returns).
        rid=$(_g12_pick 3 'if (.result != null and (.error.code // 0) != -32601) then "ok" else empty end')
        if [ "$rid" = "ok" ]; then
          bh_pass mcpServeMethods "tools/call" "dispatches a tool and returns a result (method handled, not -32601 method-not-found)"
        else
          bh_fail mcpServeMethods "tools/call" "tools/call not handled as a method"
        fi ;;
      *)
        local probe
        probe=$(printf '%s\n%s\n' "$init" '{"jsonrpc":"2.0","id":7,"method":"'"$m"'","params":{}}' \
          | _g12_run $AMI mcp serve \
          | jq -rR 'fromjson? | select(.id==7) | if (.result != null or (.error.code // 0) != -32601) then "ok" else "notfound" end' 2>/dev/null | head -1)
        if [ "$probe" = "ok" ]; then
          bh_pass mcpServeMethods "$m" "advertised JSON-RPC method is handled by ami mcp serve (not -32601)"
        else
          bh_fail mcpServeMethods "$m" "advertised method not handled (method-not-found or no response)"
        fi ;;
    esac
  done < <(bh_list_items mcpServeMethods)
}

# ── pinCategories: engine-internal env-protection pin taxonomy. ──
behave__pinCategories() {
  local c
  while IFS= read -r c; do [ -z "$c" ] && continue
    bh_delegated pinCategories "$c" "env-protection pin category (why a given env var is integrity-pinned: policy/code_loading/telemetry/dynamic_policy) — engine-internal classification, not a black-box CLI observation; covered white-box in ui core/core/test/env-protection.test.ts"
  done < <(bh_list_items pinCategories)
}

# ── runResultSummaryFields: fields on the terminal end-of-run summary event. ──
behave__runResultSummaryFields() {
  local f
  while IFS= read -r f; do [ -z "$f" ] && continue
    bh_delegated runResultSummaryFields "$f" "field is emitted only on a completed run's terminal done summary (requires a real model/inference run to populate durations, tokens, exitReason, …) — not reachable keyless; covered white-box in ui common/test/run-result-u004.test.ts (and run-result-permission-denials-w90.test.ts for permission-denial fields)"
  done < <(bh_list_items runResultSummaryFields)
}

# ── shortFlagAliases: each short flag must map to / be advertised as its long form. ──
behave__shortFlagAliases() {
  local help short long out
  help=$(_g12_run $AMI --help)
  while IFS= read -r short; do [ -z "$short" ] && continue
    long=$(bh_item_obj shortFlagAliases "$short" | jq -r '.long')
    case "$short" in
      -h)
        out=$(_g12_run $AMI "$short")
        if echo "$out" | grep -qiE 'help|usage|SuperInference:AMI CLI'; then
          bh_pass shortFlagAliases "$short" "$short drives $long (prints help/usage banner)"
        else
          bh_fail shortFlagAliases "$short" "$short did not print help: ${out##*$'\n'}"
        fi ;;
      -v|-V)
        out=$(_g12_run $AMI "$short")
        if echo "$out" | grep -qE 'superinference v[0-9]'; then
          bh_pass shortFlagAliases "$short" "$short drives $long (prints version banner)"
        else
          bh_fail shortFlagAliases "$short" "$short did not print version: ${out##*$'\n'}"
        fi ;;
      -d)
        out=$(_g12_run $AMI "$short" --version)
        if echo "$out" | grep -qE 'superinference v[0-9]'; then
          bh_pass shortFlagAliases "$short" "$short ($long) accepted alongside --version"
        else
          bh_fail shortFlagAliases "$short" "$short rejected: ${out##*$'\n'}"
        fi ;;
      -e)
        out=$(_g12_run $AMI "$short" FRITO_PROBE=1 --version)
        if echo "$out" | grep -qE 'superinference v[0-9]'; then
          bh_pass shortFlagAliases "$short" "$short KEY=VALUE ($long) accepted alongside --version"
        else
          bh_fail shortFlagAliases "$short" "$short rejected: ${out##*$'\n'}"
        fi ;;
      -n)
        out=$(_g12_run $AMI "$short" frito-probe --version)
        if echo "$out" | grep -qE 'superinference v[0-9]'; then
          bh_pass shortFlagAliases "$short" "$short <name> ($long) accepted alongside --version"
        else
          bh_fail shortFlagAliases "$short" "$short rejected: ${out##*$'\n'}"
        fi ;;
      *)
        # -p/-r/-w and any future alias: driving them starts a run/worktree, so verify
        # the alias contract is advertised (both short and long) in --help.
        if echo "$help" | grep -qF -- "$short" && echo "$help" | grep -qF -- "$long"; then
          bh_pass shortFlagAliases "$short" "$short is advertised as an alias for $long in --help"
        elif echo "$help" | grep -qF -- "$long"; then
          bh_pass shortFlagAliases "$short" "$long (aliased by $short) is documented in --help"
        else
          bh_fail shortFlagAliases "$short" "neither $short nor $long is advertised in --help"
        fi ;;
    esac
  done < <(bh_list_items shortFlagAliases)
}

# ── usageViews: TUI "Usage" inspector view tabs (←/→ navigation). ──
behave__usageViews() {
  local v
  while IFS= read -r v; do [ -z "$v" ] && continue
    bh_delegated usageViews "$v" "a view tab inside the interactive Usage inspector, reached by ←/→ navigation within the TUI (no keyless per-view CLI selector; /usage opens the inspector, it cannot print a single view non-interactively) — covered white-box in ui cli/test/inspector-usage-charts.test.ts and cli/test/e2e-pty-usage-history.test.ts"
  done < <(bh_list_items usageViews)
}

# Small helper: read a scalar at an arbitrary jq path from the live manifest.
bh_scalar_path() { jq -r "$1" "$BH_LIVE"; }
