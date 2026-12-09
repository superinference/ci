#!/bin/bash
# Behavioral handlers — group 26 (plugin/account catalog surfaces).
# One behave__<dimension> per dimension; each reports on EVERY live item/field via
# bh_pass / bh_fail / bh_untestable. Sourced into introspect-behavior.sh (uses its
# helpers: bh_list_items / bh_object_fields / bh_scalar / bh_item_obj / bh_raw and
# the FRITO env $AMI / $ENV_BASE / $PATH / $HOME / $BH_LIVE).

# ── pluginCommands (list) — plugin-contributed slash commands, distinct from the
# static `commands` dimension above (see cli/src/index-run-introspect.ts). In this
# suite's clean, keyless env no plugin is installed, so this is normally empty —
# that's the correct state, not a gap: real installation + the resulting shape
# (name/description/argumentHint/model/effort/userInvocable/modelInvocable/plugins[])
# is executably proven end to end by ci/tests/plugins.sh, which installs the real
# catalog's hello-command/shell-command bundles and asserts `--introspect`'s
# pluginCommands lists them (see its "introspect/command/<id>" checks).
behave__pluginCommands() {
  local c obj name desc userInvOk modelInvOk pluginsOk
  while IFS= read -r c; do [ -z "$c" ] && continue
    obj=$(bh_item_obj pluginCommands "$c")
    name=$(echo "$obj" | jq -r '.name // ""')
    desc=$(echo "$obj" | jq -r '.description // ""')
    userInvOk=$(echo "$obj" | jq -r '.userInvocable | type')
    modelInvOk=$(echo "$obj" | jq -r '.modelInvocable | type')
    pluginsOk=$(echo "$obj" | jq -c '(.plugins | type == "array") and (.plugins | length > 0) and (all(.plugins[]; type=="string"))')
    if [ "$name" = "$c" ] && [ -n "$name" ] && [ -n "$desc" ] && [ "$userInvOk" = "boolean" ] && [ "$modelInvOk" = "boolean" ] && [ "$pluginsOk" = "true" ]; then
      bh_pass pluginCommands "$c" "object-consistent: name==identity, non-empty description, userInvocable/modelInvocable booleans, plugins is a non-empty string array; executably tested end to end by ci/tests/plugins.sh"
    else
      bh_fail pluginCommands "$c" "malformed plugin command object (name='$name' identity='$c' desc-empty=$([ -z "$desc" ] && echo yes || echo no) userInvocable-type=$userInvOk modelInvocable-type=$modelInvOk pluginsOk=$pluginsOk)"
    fi
  done < <(bh_list_items pluginCommands)
}

# ── subscriptionLogin (object) — the /accounts plugin-login subsystem's full
# contract surface (common/src/subscription-login/*, cli/src/index-run-introspect.ts).
# Keyless shape/consistency checks only — the live login flows themselves (OAuth,
# device, apikey, custom auth, each transport, each quota parser) are executably
# tested by agent-features.sh / plugins.sh / provider-sdk-parity.sh, which is what
# every branch below points to instead of re-deriving that coverage here.
behave__subscriptionLogin() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c ".subscriptionLogin[\"$fld\"]" "$BH_LIVE")
    case "$fld" in
      experimental)
        [ "$val" = "true" ] || [ "$val" = "false" ] \
          && bh_pass subscriptionLogin experimental "boolean flag: $val" \
          || bh_fail subscriptionLogin experimental "not a boolean: $val" ;;
      commands)
        echo "$val" | jq -e 'type=="array" and length>0 and all(.[]; type=="string" and startswith("/"))' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin commands "non-empty array of /-prefixed command names: $val; each executably tested by slash-commands.sh + agent-features.sh" \
          || bh_fail subscriptionLogin commands "expected a non-empty array of /-prefixed strings: $val" ;;
      settingsFile)
        echo "$val" | jq -e 'type=="string" and length>0' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin settingsFile "non-empty filename: $val" \
          || bh_fail subscriptionLogin settingsFile "expected a non-empty string: $val" ;;
      transports)
        echo "$val" | jq -e 'type=="array" and length>0 and all(.[]; type=="string")' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin transports "non-empty string array: $val; each transport's prepare/parse executably tested by provider-sdk-parity.sh + plugins.sh" \
          || bh_fail subscriptionLogin transports "expected a non-empty string array: $val" ;;
      builtinProviders)
        echo "$val" | jq -e '
          type=="array" and length>0
          and all(.[]; (type=="object") and (.id|type=="string") and (.id|length>0) and (.transport|type=="string") and (.transport|length>0))
        ' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin builtinProviders "non-empty array of {id,transport} objects: $val; each executably tested by agent-features.sh" \
          || bh_fail subscriptionLogin builtinProviders "malformed builtinProviders entries: $val" ;;
      settableKeys)
        echo "$val" | jq -e 'type=="array" and length>0 and all(.[]; type=="string" and length>0)' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin settableKeys "non-empty string array ($(echo "$val" | jq 'length') keys)" \
          || bh_fail subscriptionLogin settableKeys "expected a non-empty string array: $val" ;;
      interchange)
        echo "$val" | jq -e 'type=="array" and all(.[]; type=="string")' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin interchange "string array: $val" \
          || bh_fail subscriptionLogin interchange "expected a string array: $val" ;;
      modelRef)
        echo "$val" | jq -e 'type=="string" and length>0' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin modelRef "non-empty model-ref syntax string: $val" \
          || bh_fail subscriptionLogin modelRef "expected a non-empty string: $val" ;;
      login)
        echo "$val" | jq -e '
          type=="object"
          and (.flows|type=="array") and (.flows|length>0) and all(.flows[]; type=="string")
          and (.flags|type=="array") and (.flags|length>0) and all(.flags[]; type=="string")
          and (.refreshTokenLogin|type=="boolean") and (.setupToken|type=="boolean")
        ' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin login "object consistent: non-empty flows[]/flags[], refreshTokenLogin/setupToken booleans; each flow executably tested by agent-features.sh" \
          || bh_fail subscriptionLogin login "malformed login object: $val" ;;
      inspectorTabs)
        echo "$val" | jq -e 'type=="array" and all(.[]; type=="string")' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin inspectorTabs "string array: $val" \
          || bh_fail subscriptionLogin inspectorTabs "expected a string array: $val" ;;
      routes)
        echo "$val" | jq -e 'type=="array" and length>0 and all(.[]; type=="string")' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin routes "non-empty string array: $val" \
          || bh_fail subscriptionLogin routes "expected a non-empty string array: $val" ;;
      quotaParsers)
        echo "$val" | jq -e 'type=="array" and length>0 and all(.[]; type=="string")' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin quotaParsers "non-empty string array: $val; each parser executably tested by provider-sdk-parity.sh + plugins.sh (custom-wire-format-example)" \
          || bh_fail subscriptionLogin quotaParsers "expected a non-empty string array: $val" ;;
      plugins)
        echo "$val" | jq -e '
          type=="object"
          and (.contributionPoint|type=="string") and (.apiVersion|type=="number")
          and (.kinds|type=="array") and (.kinds|length>0)
          and (.hooks|type=="array") and (.hooks|length>0)
          and (.providerFields|type=="array") and (.providerFields|length>0)
          and (.subcommands|type=="array") and (.subcommands|length>0)
        ' >/dev/null 2>&1 \
          && bh_pass subscriptionLogin plugins "object consistent: contributionPoint/apiVersion scalars + non-empty kinds/hooks/providerFields/subcommands arrays; the whole contract executably tested by ci/tests/plugins.sh against the real superinference/plugins catalog" \
          || bh_fail subscriptionLogin plugins "malformed plugins object: $val" ;;
      *)
        bh_untestable subscriptionLogin "$fld" "new field — add an assertion in tests/introspect-behavior/26-plugin-catalog-surfaces.sh" ;;
    esac
  done < <(bh_object_fields subscriptionLogin)
}
