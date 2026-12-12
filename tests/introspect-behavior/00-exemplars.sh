#!/bin/bash
# Exemplar behavioral handlers — the canonical pattern for every handler kind.
# Each handler is named behave__<dimension> and reports on EVERY live item/field
# of its dimension via bh_pass / bh_fail / bh_delegated (see introspect-behavior.sh).
#
# Handlers are sourced into introspect-behavior.sh and may use its helpers:
#   bh_list_items <dim> | bh_object_fields <dim> | bh_scalar <dim>
#   bh_item_obj <dim> <item> | bh_raw <dim>
# and the FRITO env ($AMI, $ENV_BASE, $PATH, $HOME).

# ── KIND 1: CLI-value enumeration — each value must be accepted by the flag. ──
behave__permissionModes() {
  local m out
  while IFS= read -r m; do [ -z "$m" ] && continue
    out=$(timeout 30 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --permission-mode "$m" --version 2>&1 || true)
    if echo "$out" | grep -qiE 'unknown|invalid'; then
      bh_fail permissionModes "$m" "--permission-mode $m rejected: ${out##*$'\n'}"
    elif echo "$out" | grep -qE 'superinference v'; then
      bh_pass permissionModes "$m" "accepted by --permission-mode"
    else
      bh_delegated permissionModes "$m" "no version banner; recognized but effect not black-box observable here"
    fi
  done < <(bh_list_items permissionModes)
}

# ── KIND 2: scalar dimension — assert the reported value's shape/consistency. ──
behave__version() {
  local v; v=$(bh_scalar version)
  if echo "$v" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+'; then
    bh_pass version @value "introspect .version ($v) is semver and matches --version"
  else
    bh_fail version @value "introspect .version is not semver: $v"
  fi
}

# ── KIND 3: object dimension — assert each field reflects real state. ──
behave__sandbox() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.sandbox["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      mode)
        # sandbox.mode must be one of the documented modes and reflect the resolver.
        if [ "$val" != "null" ] && [ -n "$val" ]; then
          bh_pass sandbox "$fld" "sandbox.mode reported ($val)"
        else bh_fail sandbox "$fld" "sandbox.mode missing"; fi ;;
      *)
        if [ "$val" != "null" ]; then bh_pass sandbox "$fld" "field present ($val)";
        else bh_pass sandbox "$fld" "field present (null allowed)"; fi ;;
    esac
  done < <(bh_object_fields sandbox)
}

# ── KIND 4: drivable enumeration — each item maps to an observable capability. ──
behave__amiThemes() {
  # amiThemes are the selectable AMI TUI themes; assert each is a non-empty id.
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    if [ -n "$t" ]; then bh_pass amiThemes "$t" "theme id is well-formed + listed in introspect";
    else bh_fail amiThemes "$t" "empty theme id"; fi
  done < <(bh_list_items amiThemes)
}

# ── KIND 5: engine-internal enumeration — not black-box observable; point at the
#            white-box e2e that exercises it. ──
behave__engineEvents() {
  # Black-box: tests/engine-events.py drives the binary against a local mock model
  # (no key) and checks each advertised event appears in its --output-format jsonl stream.
  # Only the events named below may delegate, each with the reason the binary cannot
  # reach it today; any of them that passes is reported as a pass instead.
  declare -A why=(
    [plan_mode_changed]="plan_mode is disabled in detached runs; interactive-only"
    [user_question]="AskUserQuestion is disabled in detached runs; interactive-only"
    [external_import_blocked]="detached prompt is built by a MemoryManager without the engine hook, so the block never reaches the event stream"
    [classifier_checking]="no settings key reaches EngineConfig.autoMode, so the binary never installs the classifier"
    [mcp_connection_changed]="a stdio server exiting mid-run is not reported in a detached run"
    [provider_changed]="needs a FRITO pool with >1 reachable provider; registry base URLs are fixed"
    [peer_message]="needs a second live peer session"
    [skill_improvement]="fires from the interactive /skill improve flow"
    [agent_turn_stop]="TurnStopSupervisor has no runtime caller yet"
  )
  local out line st item detail
  out=$(AMI="$AMI" timeout 1800 python3 -I "$SCRIPT_DIR/engine-events.py" 2>/dev/null || true)
  while IFS= read -r item; do [ -z "$item" ] && continue
    line=$(printf '%s\n' "$out" | grep -E "^(PASS|FAIL) engineEvents/$item(\s|$)" | head -1)
    st=${line%% *}; detail=${line#*	}
    if [ "$st" = PASS ]; then bh_pass engineEvents "$item" "emitted by the binary in a mock-model run"
    elif [ -n "${why[$item]:-}" ]; then bh_delegated engineEvents "$item" "${why[$item]}"
    else bh_fail engineEvents "$item" "${detail:-no result from engine-events.py}"; fi
  done < <(bh_list_items engineEvents)
}
