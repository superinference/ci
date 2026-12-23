#!/bin/bash
# Behavioral handlers for agent surfaces that shipped without one: the introspection
# enum registry, background workflows (/flows), the stance-capability coverage matrix,
# and skill stub disclosure. Each asserts consistency with the REST of the manifest (or
# drives the binary), not mere presence.

# ── KIND 3 (object of enums): every advertised enum is a non-empty set of distinct,
#    non-empty string values — the contract any consumer (docs, pickers) relies on. ──
behave__introspectionEnums() {
  local fld verdict
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    verdict=$(jq -r --arg f "$fld" '.introspectionEnums[$f] as $v
      | if ($v|type) != "array" then "not an array"
        elif ($v|length) == 0 then "empty"
        elif ([$v[] | select((type != "string") or (. == ""))] | length) > 0 then "non-string or empty value"
        elif ($v|unique|length) != ($v|length) then "duplicate values"
        else "ok \($v|length)" end' "$BH_LIVE")
    case "$verdict" in
      ok*) bh_pass introspectionEnums "$fld" "${verdict#ok } distinct values" ;;
      *)   bh_fail introspectionEnums "$fld" "$verdict" ;;
    esac
  done < <(bh_object_fields introspectionEnums)
}

# ── KIND 3: background workflows — every field must point at a real surface. ──
behave__backgroundWorkflows() {
  local fld ok
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      tool)
        ok=$(jq -r '.backgroundWorkflows.tool as $t | [.tools[]?.name] | index($t) != null' "$BH_LIVE") ;;
      monitorCommand)
        # The command may carry a subcommand ("/agents workflows"): its first word must be a command.
        ok=$(jq -r '(.backgroundWorkflows.monitorCommand | ltrimstr("/") | split(" ")[0]) as $c | [.commands[]?.name] | index($c) != null' "$BH_LIVE") ;;
      actions|flowsActions)
        # Every action has its form in the command's usage text: list = /agents workflows,
        # show = /agents workflows <id>, any other action = /agents workflows <action> ….
        # (Releases before 1.0.0 name the field flowsActions and the command /flows.)
        ok=$(jq -r --arg f "$fld" '(.backgroundWorkflows.monitorCommand | ltrimstr("/")) as $c
          | ([.commands[]? | select(.name == ($c | split(" ")[0])) | .description] | first // "") as $d
          | (.backgroundWorkflows[$f] | length > 0)
            and ([.backgroundWorkflows[$f][]
                  | (if . == "list" then "/" + $c elif . == "show" then $c + " <" else $c + " " + . end) as $form
                  | select(($d | contains($form)) | not)] | length == 0)' "$BH_LIVE") ;;
      gate)
        ok=$(jq -r '.backgroundWorkflows.gate as $g | [.capabilityGates[]?.id] | index($g) != null' "$BH_LIVE") ;;
      sizeConfigKey)
        ok=$(jq -r '.backgroundWorkflows.sizeConfigKey as $k | [.settableConfigKeys[]? | if type=="object" then (.key // .name) else . end] | index($k) != null' "$BH_LIVE") ;;
      sizes)
        ok=$(jq -r '(.backgroundWorkflows.sizes | length > 0) and (.backgroundWorkflows.sizes | index("off") != null)' "$BH_LIVE") ;;
      defaultDetached)
        ok=$(jq -r '(.backgroundWorkflows.defaultDetached | type) == "boolean"' "$BH_LIVE") ;;
      taskKind|behavior)
        ok=$(jq -r --arg f "$fld" '(.backgroundWorkflows[$f] | type) == "string" and (.backgroundWorkflows[$f] | length > 0)' "$BH_LIVE") ;;
      *) bh_delegated backgroundWorkflows "$fld" "new field — add an assertion"; continue ;;
    esac
    if [ "$ok" = "true" ]; then bh_pass backgroundWorkflows "$fld" "consistent with the rest of the manifest"
    else bh_fail backgroundWorkflows "$fld" "does not resolve against the manifest: $(jq -c --arg f "$fld" '.backgroundWorkflows[$f]' "$BH_LIVE")"; fi
  done < <(bh_object_fields backgroundWorkflows)
}

# ── KIND 3: stance coverage matrix — the rollup must be derivable from the rows. ──
behave__capabilityCoverage() {
  local fld ok
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      agents)
        ok=$(jq -r '.capabilityCoverage as $c | ($c.agents | length > 0)
          and ([$c.agents[] | select((.agent|type) != "string" or (.canActivateStances|type) != "boolean"
               or (.toolRestricted|type) != "boolean" or ((.coveredStances - $c.stances) | length) > 0)] | length == 0)' "$BH_LIVE") ;;
      stances)
        ok=$(jq -r '(.capabilityCoverage.stances | type) == "array"' "$BH_LIVE") ;;
      rollup)
        ok=$(jq -r '.capabilityCoverage as $c
          | ($c.agents | length) as $a | ($c.stances | length) as $s
          | ([$c.agents[] | select(.canActivateStances)] | length) as $can
          | ([$c.agents[] | select(.toolRestricted)] | length) as $tr
          | $c.rollup | startswith("\($a) agents × \($s) stances; \($can) can activate stances (\($tr) tool-restricted)")' "$BH_LIVE") ;;
      *) bh_delegated capabilityCoverage "$fld" "new field — add an assertion"; continue ;;
    esac
    if [ "$ok" = "true" ]; then bh_pass capabilityCoverage "$fld" "consistent with the agent rows"
    else bh_fail capabilityCoverage "$fld" "inconsistent: $(jq -c --arg f "$fld" '.capabilityCoverage[$f]' "$BH_LIVE" | head -c 200)"; fi
  done < <(bh_object_fields capabilityCoverage)
}

# ── KIND 3 + env round-trip: the named env knob must flip `enabled`. ──
behave__skillStubDisclosure() {
  local fld knob on
  knob=$(jq -r '.skillStubDisclosure.envKnob' "$BH_LIVE")
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      envKnob)
        if echo "$knob" | grep -qE '^[A-Z][A-Z0-9_]+$'; then bh_pass skillStubDisclosure envKnob "env knob $knob"
        else bh_fail skillStubDisclosure envKnob "not an env var name: $knob"; fi ;;
      enabled)
        on=$(env -i PATH="$PATH" HOME="$HOME" $ENV_BASE "$knob=1" $AMI --introspect 2>/dev/null | jq -r '.skillStubDisclosure.enabled')
        if [ "$(jq -r '.skillStubDisclosure.enabled' "$BH_LIVE")" = "false" ] && [ "$on" = "true" ]; then
          bh_pass skillStubDisclosure enabled "off by default; $knob=1 turns it on"
        else bh_fail skillStubDisclosure enabled "expected off by default and on with $knob=1 (got default=$(jq -r '.skillStubDisclosure.enabled' "$BH_LIVE"), with knob=$on)"; fi ;;
      *) bh_delegated skillStubDisclosure "$fld" "new field — add an assertion" ;;
    esac
  done < <(bh_object_fields skillStubDisclosure)
}
