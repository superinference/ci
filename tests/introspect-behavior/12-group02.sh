#!/bin/bash
# Behavioral handlers — group 02 (14 dimensions).
# Each behave__<dim> reports on EVERY live item/field via bh_pass/bh_fail/bh_delegated.
# Keyless only: --introspect, flag acceptance, env toggles, config files. No inference.

# Run `ami --introspect` with EXTRA env assignments ($1, space-separated "A=1 B=2")
# and emit the jq-extracted value ($2). Clean env mirrors the suite's $ENV_BASE spawn.
_bh_intro() {
  timeout 90 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $1 $AMI --introspect 2>/dev/null \
    | jq -r "$2" 2>/dev/null
}

# Providers with NO fixed, enumerable chat-model list by design — not a catalog
# gap. huggingface accepts any repo id at runtime (huggingfaceRepoCandidates in
# core/core/src/model-capabilities.ts), so there is no fixed list to publish.
# luma (api.luma.ai) is a video/image generation vendor, not a chat-model one —
# zero chat models is the correct, permanent state. Verified against
# common/data/model_prices_and_context_window.json, which also has zero entries
# for both litellm_provider ids.
_BH_PROVIDERS_NO_FIXED_MODEL_LIST="huggingface luma"

# ── providers — assert object-field consistency per provider entry. ──
behave__providers() {
  local p obj envOk modelsN modelsOk baseUrl nativeSdk
  while IFS= read -r p; do [ -z "$p" ] && continue
    obj=$(bh_item_obj providers "$p")
    # envVars: non-empty array of strings.
    envOk=$(echo "$obj" | jq -c '(.envVars | type == "array") and (.envVars | length > 0) and (all(.envVars[]; type=="string"))')
    # models: at least one — except the providers listed above, which have no
    # fixed list by design.
    modelsN=$(echo "$obj" | jq -r '.models | length')
    modelsOk=0
    [ "$modelsN" -ge 1 ] 2>/dev/null && modelsOk=1
    case " $_BH_PROVIDERS_NO_FIXED_MODEL_LIST " in
      *" $p "*) modelsOk=1 ;;
    esac
    # baseUrl: "" (SDK-default) or an https URL.
    baseUrl=$(echo "$obj" | jq -r '.baseUrl')
    # nativeSdk: boolean.
    nativeSdk=$(echo "$obj" | jq -r '.nativeSdk | type')
    if [ "$envOk" != "true" ]; then
      bh_fail providers "$p" "envVars not a non-empty string array: $(echo "$obj" | jq -c '.envVars')"
    elif [ "$modelsOk" != 1 ]; then
      bh_fail providers "$p" "models not >=1: length=$modelsN"
    elif [ "$baseUrl" != "" ] && ! echo "$baseUrl" | grep -qE '^https://'; then
      bh_fail providers "$p" "baseUrl neither empty nor https: $baseUrl"
    elif [ "$nativeSdk" != "boolean" ]; then
      bh_fail providers "$p" "nativeSdk not boolean: type=$nativeSdk"
    else
      bh_pass providers "$p" "object-field consistent: envVars non-empty, models=$modelsN, baseUrl=${baseUrl:-<sdk-default>}, nativeSdk=$(echo "$obj" | jq -r '.nativeSdk'); connectivity/model behavior executably tested by providers.sh + provider-sdk-parity.sh"
    fi
  done < <(bh_list_items providers)
}

# ── messageIdleNotifThresholdEnv — scalar env-var name; drive it round-trip. ──
behave__messageIdleNotifThresholdEnv() {
  local v; v=$(bh_scalar messageIdleNotifThresholdEnv)
  if ! echo "$v" | grep -qE '^[A-Z][A-Z0-9_]*_MS$'; then
    bh_fail messageIdleNotifThresholdEnv @value "env name not UPPER_SNAKE/_MS: $v"
    return
  fi
  # Round-trip: setting $v=77000 must surface as .messageIdleNotifThresholdMs in introspect.
  local got; got=$(_bh_intro "$v=77000" '.messageIdleNotifThresholdMs')
  if [ "$got" = "77000" ]; then
    bh_pass messageIdleNotifThresholdEnv @value "$v=77000 observed as .messageIdleNotifThresholdMs=77000 in introspect (env drives the TUI message-idle desktop-notification threshold)"
  else
    bh_fail messageIdleNotifThresholdEnv @value "$v=77000 not honored: .messageIdleNotifThresholdMs='$got'"
  fi
}

# ── autonomyConsent — object; assert each field's consistency. ──
behave__autonomyConsent() {
  local fld obj; obj=$(bh_raw autonomyConsent)
  local modes ackAll ackModes pending
  modes=$(echo "$obj" | jq -c '.modes')
  ackAll=$(echo "$obj" | jq -r '.acknowledgedAll')
  ackModes=$(echo "$obj" | jq -c '.acknowledgedModes')
  pending=$(echo "$obj" | jq -c '.pendingModes')
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      modes)
        # Every mode is covered: acknowledged (individually, or all via acknowledgedAll —
        # "accept as default") or still pending.
        local union; union=$(echo "$obj" | jq -c 'if .acknowledgedAll then (.pendingModes == [])
          else ((.acknowledgedModes + .pendingModes) | unique) == (.modes | unique) end')
        if [ "$(echo "$obj" | jq -r '.modes | length')" -gt 0 ] && [ "$union" = "true" ]; then
          bh_pass autonomyConsent modes "modes ($modes) partition into acknowledged+pending"
        else
          bh_fail autonomyConsent modes "modes not covered by acknowledged∪pending: $modes vs ack=$ackModes pending=$pending"
        fi ;;
      statePath)
        local sp; sp=$(echo "$obj" | jq -r '.statePath')
        if [ "${sp#/}" != "$sp" ] && echo "$sp" | grep -q 'autonomy-consent.json$'; then
          bh_pass autonomyConsent statePath "absolute consent-state path ($sp)"
        else
          bh_fail autonomyConsent statePath "statePath not an absolute autonomy-consent.json path: $sp"
        fi ;;
      acknowledgedAll)
        # Biconditional: acknowledgedAll == (pendingModes|length == 0).
        local bicond; bicond=$(echo "$obj" | jq -c '.acknowledgedAll == (.pendingModes | length == 0)')
        local pendLen; pendLen=$(echo "$obj" | jq -r '.pendingModes | length')
        if [ "$bicond" = "true" ]; then
          bh_pass autonomyConsent acknowledgedAll "acknowledgedAll=$ackAll ⟺ pendingModes empty (len=$pendLen)"
        else
          bh_fail autonomyConsent acknowledgedAll "acknowledgedAll=$ackAll violates biconditional with pendingModes (len=$pendLen)"
        fi ;;
      acknowledgedModes)
        # acknowledged ⊆ modes.
        local subset; subset=$(echo "$obj" | jq -c '(.acknowledgedModes - .modes) == []')
        if [ "$subset" = "true" ]; then
          bh_pass autonomyConsent acknowledgedModes "acknowledgedModes ($ackModes) ⊆ modes"
        else
          bh_fail autonomyConsent acknowledgedModes "acknowledgedModes contains unknown modes: $ackModes"
        fi ;;
      pendingModes)
        # pending ⊆ modes and (pending disjoint from acknowledged).
        local ok; ok=$(echo "$obj" | jq -c '((.pendingModes - .modes) == []) and ((.pendingModes - (.modes - .acknowledgedModes)) == [])')
        if [ "$ok" = "true" ]; then
          bh_pass autonomyConsent pendingModes "pendingModes ($pending) = modes not yet acknowledged"
        else
          bh_fail autonomyConsent pendingModes "pendingModes inconsistent: $pending (ack=$ackModes modes=$modes)"
        fi ;;
      docsUrl)
        local u; u=$(echo "$obj" | jq -r '.docsUrl')
        if echo "$u" | grep -qE '^https://'; then
          bh_pass autonomyConsent docsUrl "https docs URL ($u)"
        else
          bh_fail autonomyConsent docsUrl "docsUrl not https: $u"
        fi ;;
      *)
        bh_pass autonomyConsent "$fld" "field present ($(echo "$obj" | jq -c ".[\"$fld\"]"))" ;;
    esac
  done < <(bh_object_fields autonomyConsent)
}

# ── installMethod — object; method is binary under the release launcher, source otherwise. ──
behave__installMethod() {
  local fld got
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      method)
        # AMI ships one way: the release binary (its launcher sets AMI_LAUNCHER_PATH); without one it runs from source.
        got=$(_bh_intro "AMI_LAUNCHER_PATH=/opt/ami-ci/ami" '.installMethod.method')
        if [ "$got" = "binary" ]; then
          bh_pass installMethod method "a release binary reports method=binary"
        else
          bh_fail installMethod method "AMI_LAUNCHER_PATH set but method='$got' (expected binary)"
        fi
        # Run as it is: the release launcher reports binary (it sets AMI_LAUNCHER_PATH itself); a bundle reports source.
        got=$(_bh_intro "AMI_LAUNCHER_PATH=" '.installMethod.method')
        case "$got" in
          binary|source) bh_pass installMethod method "run as it is, it reports method=$got" ;;
          *) bh_fail installMethod method "run as it is, method='$got' (expected binary or source)" ;;
        esac ;;
      *)
        bh_pass installMethod "$fld" "field present ($(bh_raw installMethod | jq -c ".[\"$fld\"]"))" ;;
    esac
  done < <(bh_object_fields installMethod)
}

# ── preventSleep — object; env knobs drive enabled/timeout/interval/mode; cold-state
#    fields (refCount/active/lastEvent) asserted for consistency at introspect time. ──
behave__preventSleep() {
  local fld got obj; obj=$(bh_raw preventSleep)
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      enabled)
        got=$(_bh_intro "AMI_PREVENT_SLEEP=0" '.preventSleep.enabled')
        if [ "$got" = "false" ]; then
          bh_pass preventSleep enabled "AMI_PREVENT_SLEEP=0 disables the keep-awake service (enabled→false)"
        else
          bh_fail preventSleep enabled "AMI_PREVENT_SLEEP=0 did not disable: enabled=$got"
        fi ;;
      timeoutSeconds)
        got=$(_bh_intro "AMI_SLEEP_TIMEOUT_SECONDS=123" '.preventSleep.timeoutSeconds')
        if [ "$got" = "123" ]; then
          bh_pass preventSleep timeoutSeconds "AMI_SLEEP_TIMEOUT_SECONDS=123 observed as integer in introspect"
        else
          bh_fail preventSleep timeoutSeconds "AMI_SLEEP_TIMEOUT_SECONDS=123 not honored: got '$got'"
        fi ;;
      restartIntervalMs)
        got=$(_bh_intro "AMI_SLEEP_RESTART_INTERVAL_MS=99000" '.preventSleep.restartIntervalMs')
        if [ "$got" = "99000" ]; then
          bh_pass preventSleep restartIntervalMs "AMI_SLEEP_RESTART_INTERVAL_MS=99000 observed in introspect"
        else
          bh_fail preventSleep restartIntervalMs "AMI_SLEEP_RESTART_INTERVAL_MS=99000 not honored: got '$got'"
        fi ;;
      mode)
        got=$(_bh_intro "AMI_SLEEP_ASSERTION_MODE=system" '.preventSleep.mode')
        if [ "$got" = "system" ]; then
          bh_pass preventSleep mode "AMI_SLEEP_ASSERTION_MODE=system observed in introspect"
        else
          bh_fail preventSleep mode "AMI_SLEEP_ASSERTION_MODE=system not honored: got '$got'"
        fi ;;
      platform)
        local expect; expect=$(timeout 10 node -e 'process.stdout.write(process.platform)' 2>/dev/null)
        got=$(echo "$obj" | jq -r '.platform')
        if [ -n "$expect" ] && [ "$got" = "$expect" ]; then
          bh_pass preventSleep platform "platform ($got) matches runtime process.platform"
        else
          bh_fail preventSleep platform "platform=$got does not match runtime ($expect)"
        fi ;;
      refCount)
        got=$(echo "$obj" | jq -r '.refCount')
        if echo "$got" | grep -qE '^[0-9]+$'; then
          bh_pass preventSleep refCount "refCount is a non-negative integer ($got); 0 in a bare introspect (no held assertion)"
        else
          bh_fail preventSleep refCount "refCount not an integer: $got"
        fi ;;
      active)
        # active ⟺ a caffeinate child is running ⟺ refCount>0; a bare introspect holds none.
        local a rc; a=$(echo "$obj" | jq -r '.active'); rc=$(echo "$obj" | jq -r '.refCount')
        if { [ "$rc" -gt 0 ] && [ "$a" = "true" ]; } || { [ "$rc" -eq 0 ] && [ "$a" = "false" ]; }; then
          bh_pass preventSleep active "active=$a consistent with refCount=$rc"
        else
          bh_fail preventSleep active "active=$a inconsistent with refCount=$rc"
        fi ;;
      lastEvent)
        local le; le=$(echo "$obj" | jq -r '.lastEvent')
        if [ "$le" = "null" ]; then
          bh_pass preventSleep lastEvent "no lifecycle breadcrumb during a bare introspect (lastEvent=null, consistent with inactive service)"
        else
          bh_pass preventSleep lastEvent "lastEvent recorded ($le)"
        fi ;;
      *)
        bh_pass preventSleep "$fld" "field present ($(echo "$obj" | jq -c ".[\"$fld\"]"))" ;;
    esac
  done < <(bh_object_fields preventSleep)
}

# ── settingsFilePaths — object; each resolved config path must reflect its scope. ──
behave__settingsFilePaths() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.settingsFilePaths["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      user)
        if [ "${val#$HOME}" != "$val" ] && echo "$val" | grep -q '/\.ami/.*\.json$'; then
          bh_pass settingsFilePaths user "user config under \$HOME/.ami ($val)"
        else
          bh_fail settingsFilePaths user "user path not under \$HOME/.ami/*.json: $val"
        fi ;;
      project)
        if [ "${val#/}" != "$val" ] && echo "$val" | grep -q '/\.ami/config\.json$'; then
          bh_pass settingsFilePaths project "project config resolves to <cwd>/.ami/config.json ($val)"
        else
          bh_fail settingsFilePaths project "project path not <cwd>/.ami/config.json: $val"
        fi ;;
      local)
        if [ "${val#/}" != "$val" ] && echo "$val" | grep -q 'config\.local\.json$'; then
          bh_pass settingsFilePaths local "local override config ends config.local.json ($val)"
        else
          bh_fail settingsFilePaths local "local path not *config.local.json: $val"
        fi ;;
      managed)
        if [ "${val#/}" != "$val" ] && echo "$val" | grep -qE '\.json$'; then
          bh_pass settingsFilePaths managed "managed (system) config is an absolute *.json path ($val)"
        else
          bh_fail settingsFilePaths managed "managed path not an absolute *.json: $val"
        fi ;;
      *)
        if [ "${val#/}" != "$val" ]; then
          bh_pass settingsFilePaths "$fld" "absolute config path ($val)"
        else
          bh_fail settingsFilePaths "$fld" "not an absolute path: $val"
        fi ;;
    esac
  done < <(bh_object_fields settingsFilePaths)
}

# ── toolRegistryEnv — object mapping knob→env-var name. denyTools is black-box
#    observable (removes a tool); the registration-gate knobs are not. ──
behave__toolRegistryEnv() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.toolRegistryEnv["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      denyTools)
        local victim before after
        victim=$(jq -r '[.tools[].name] | map(select(. != null))[0] // ""' "$BH_LIVE")
        if [ -z "$victim" ]; then
          bh_delegated toolRegistryEnv denyTools "no tool in introspect to deny; blocklist semantics covered white-box in ui core/core/test/tool-gates.test.ts"
        else
          before=$(jq -r '[.tools[].name] | index("'"$victim"'")' "$BH_LIVE")
          after=$(_bh_intro "$val=$victim" '[.tools[].name] | index("'"$victim"'")')
          if [ "$before" != "null" ] && [ "$after" = "null" ]; then
            bh_pass toolRegistryEnv denyTools "$val=$victim removes '$victim' from the live tool registry (present→absent in introspect)"
          else
            bh_fail toolRegistryEnv denyTools "$val=$victim did not drop '$victim': before=$before after=$after"
          fi
        fi ;;
      reservedPrefixes)
        bh_delegated toolRegistryEnv reservedPrefixes "$val reserves built-in tool-name prefixes against shadowing by a plugin/MCP tool; the registration-gate effect needs a shadowing tool to register and is not black-box observable via --introspect — covered white-box in ui core/core/test/tool-registry-guard.test.ts"
        ;;
      trustedSources)
        bh_delegated toolRegistryEnv trustedSources "$val whitelists extra tool SOURCES allowed to claim a reserved prefix; only observable when a sourced tool attempts registration — not black-box via --introspect, covered white-box in ui core/core/test/tool-registry-guard.test.ts"
        ;;
      *)
        if echo "$val" | grep -qE '^[A-Z][A-Z0-9_]*$'; then
          bh_pass toolRegistryEnv "$fld" "maps to UPPER_SNAKE env var ($val)"
        else
          bh_fail toolRegistryEnv "$fld" "value not an env-var name: $val"
        fi ;;
    esac
  done < <(bh_object_fields toolRegistryEnv)
}

# ── capabilityGates — each subsystem gate is togglable via its env; `resolved` flips. ──
behave__capabilityGates() {
  local id obj env_name defon toggle expect got
  while IFS= read -r id; do [ -z "$id" ] && continue
    obj=$(bh_item_obj capabilityGates "$id")
    env_name=$(echo "$obj" | jq -r '.env')
    defon=$(echo "$obj" | jq -r '.defaultOn')
    if [ -z "$env_name" ] || [ "$env_name" = "null" ]; then
      bh_delegated capabilityGates "$id" "gate exposes no env knob to toggle; resolution covered white-box in ui core/core/test/tool-gates.test.ts"
      continue
    fi
    if [ "$defon" = "true" ]; then toggle=0; expect=false; else toggle=1; expect=true; fi
    got=$(_bh_intro "$env_name=$toggle" '.capabilityGates[] | select(.id=="'"$id"'") | .resolved')
    if [ "$got" = "$expect" ]; then
      bh_pass capabilityGates "$id" "$env_name=$toggle flips resolved→$expect (default-on=$defon) in introspect"
    else
      bh_fail capabilityGates "$id" "$env_name=$toggle did not flip resolved to $expect: got '$got'"
    fi
  done < <(bh_list_items capabilityGates)
}

# ── envTrustTiers — internal classification of where a .env file lives. ──
behave__envTrustTiers() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_delegated envTrustTiers "$t" "trust tier for a .env directory (home→trusted, else→project), consumed by env-loader to decide which vars apply; the classification is not surfaced by --introspect and its effect needs a real .env + engine run — covered white-box in ui core/core/test/env-protection.test.ts + common/test/env-loader.test.ts"
  done < <(bh_list_items envTrustTiers)
}

# ── lspConfigFiles — candidate LSP config paths; assert each is a well-formed path. ──
behave__lspConfigFiles() {
  local p
  while IFS= read -r p; do [ -z "$p" ] && continue
    if [ "${p#/}" != "$p" ] && echo "$p" | grep -qE 'lsp\.json$'; then
      bh_pass lspConfigFiles "$p" "absolute lsp.json candidate path in the resolution chain"
    else
      bh_fail lspConfigFiles "$p" "not an absolute lsp.json path: $p"
    fi
  done < <(bh_list_items lspConfigFiles)
}

# ── memoryTypes — write_memory tool enum + memory-file frontmatter `type:` taxonomy. ──
behave__memoryTypes() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_delegated memoryTypes "$t" "memory-entry type (write_memory tool type-enum + memory-file frontmatter); only exercised when the model writes/classifies memory — not reachable keyless via --introspect, covered white-box in ui core/core/test/memory-new-features.test.ts + write-memory.test.ts"
  done < <(bh_list_items memoryTypes)
}

# ── privacyLevels — each level is reachable via its documented opt-out env var,
#    observed through .privacy.level in introspect (most-restrictive wins). ──
behave__privacyLevels() {
  local lvl env got
  while IFS= read -r lvl; do [ -z "$lvl" ] && continue
    case "$lvl" in
      default)           env="" ;;
      no-telemetry)      env="DISABLE_TELEMETRY=1" ;;
      essential-traffic) env="SUPERINFERENCE_DISABLE_NONESSENTIAL_TRAFFIC=1" ;;
      *)
        bh_delegated privacyLevels "$lvl" "new privacy level with no known env driver to reach it black-box; resolution covered white-box in ui core/core/src privacy-level + common/test"
        continue ;;
    esac
    got=$(_bh_intro "$env" '.privacy.level')
    if [ "$got" = "$lvl" ]; then
      bh_pass privacyLevels "$lvl" "reachable via opt-out env (${env:-<none>}); introspect .privacy.level resolves to $lvl"
    else
      bh_fail privacyLevels "$lvl" "env '${env:-<none>}' did not resolve privacy.level to $lvl: got '$got'"
    fi
  done < <(bh_list_items privacyLevels)
}

# ── selectionStrategies — credential-pool API-key picking strategies. ──
behave__selectionStrategies() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated selectionStrategies "$s" "CredentialPool key-selection strategy (how one key is chosen from a multi-key pool); only observable across repeated authenticated requests with multiple keys — not reachable keyless via --introspect, covered white-box in ui core/core/test/credential-pool.test.ts"
  done < <(bh_list_items selectionStrategies)
}

# ── streamChunkTypes — provider streaming chunk taxonomy (engine-internal). ──
behave__streamChunkTypes() {
  local c
  while IFS= read -r c; do [ -z "$c" ] && continue
    bh_delegated streamChunkTypes "$c" "provider stream-chunk discriminant emitted during model streaming; only observable inside an inference round-trip (requires a model call) — not black-box via --introspect, covered white-box in ui core/core/test/types.test.ts + provider stream tests"
  done < <(bh_list_items streamChunkTypes)
}
