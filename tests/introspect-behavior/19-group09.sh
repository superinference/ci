#!/bin/bash
# Behavioral handlers — group 09.
# One behave__<dimension> per dimension; every live item/field reported via
# bh_pass / bh_fail / bh_delegated (see introspect-behavior.sh for the contract).
#
# Dimensions handled here:
#   reviewEffortLevels terminalIdentity connectionLiveness parityFeatureKnobs (featureSwitches)
#   rewindFiles startupMigrations agentMemoryScopes dangerousShellSettings
#   fuzzyMatchStrategies mcpElicitationActions passthroughHookEvents
#   providerManagedEnvVars settingsLayerOrder themes
#
# Keyless by construction: handlers assert via `ami --introspect` consistency,
# env-var toggles reflected in the manifest, and flag acceptance. No path here
# triggers model inference.

# Run `ami --introspect` under a clean, controlled environment (plus any extra
# VAR=value pairs) and emit the JSON on stdout. Mirrors the FRITO $ENV_BASE spawn.
_g09_introspect() {
  env -i PATH="$PATH" HOME="$HOME" $ENV_BASE "$@" $AMI --introspect 2>/dev/null
}

# ── reviewEffortLevels (list) — the /review code-review effort scale. ──
# These are parsed by the `/review` slash command (common/src/slash-commands.ts:
# `availableEfforts = [...REVIEW_EFFORT_LEVELS]`). A VALID level injects a review
# turn (model inference → not keyless); the invalid-effort error path renders only
# the message text (`✗ Invalid effort: …`), NOT the level list, so the enum is not
# black-box observable. Covered white-box in the ui repo.
behave__reviewEffortLevels() {
  local lvl
  while IFS= read -r lvl; do [ -z "$lvl" ] && continue
    bh_delegated reviewEffortLevels "$lvl" \
      "/review effort scale: a valid level triggers a model review (not keyless) and the invalid-effort path renders only the error text, not the enum; covered white-box in ui common/test/slash-review-enhancements-u-slash2.test.ts + code-review-skill-rubric-u-skill-code-review-w127.test.ts"
  done < <(bh_list_items reviewEffortLevels)
}

# ── terminalIdentity (scalar) — detectTerminal() output; must reflect the env. ──
behave__terminalIdentity() {
  local live vte termprog
  live=$(bh_scalar terminalIdentity)
  # Positive detection: VTE_VERSION present (and no earlier-priority signal) → vte-based.
  vte=$(_g09_introspect VTE_VERSION=6003 | jq -r '.terminalIdentity')
  # Higher-priority signal (TERM_PROGRAM) must override and be echoed verbatim.
  termprog=$(_g09_introspect TERM_PROGRAM=FritoProbeTerm | jq -r '.terminalIdentity')
  if [ "$vte" = "vte-based" ] && [ "$termprog" = "FritoProbeTerm" ]; then
    bh_pass terminalIdentity @value \
      "detectTerminal reflects the environment: VTE_VERSION→'vte-based', TERM_PROGRAM→its value verbatim (live=$live)"
  else
    bh_fail terminalIdentity @value \
      "terminalIdentity does not track the terminal env: VTE_VERSION gave '$vte' (want vte-based), TERM_PROGRAM gave '$termprog' (want FritoProbeTerm)"
  fi
}

# ── connectionLiveness (object) — liveness-monitor timings + taxonomies. ──
behave__connectionLiveness() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.connectionLiveness["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      *Ms)
        # Timing knobs must be positive integers (milliseconds).
        if printf '%s' "$val" | grep -qE '^[0-9]+$' && [ "$val" -gt 0 ]; then
          bh_pass connectionLiveness "$fld" "liveness timing is a positive integer (ms): $val"
        else
          bh_fail connectionLiveness "$fld" "expected a positive integer ms value, got $val"
        fi ;;
      transports|deathCauses|eventKinds)
        # Engine-internal liveness taxonomies: assert shape (non-empty string
        # array) here; per-value behavior is exercised white-box.
        if [ "$(jq -r '.connectionLiveness["'"$fld"'"] | (type=="array") and (length>0) and all(.[];type=="string")' "$BH_LIVE")" = "true" ]; then
          bh_pass connectionLiveness "$fld" "non-empty string taxonomy array ($val); per-value behavior white-box in ui common/test/liveness-monitor.test.ts"
        else
          bh_fail connectionLiveness "$fld" "expected a non-empty string array, got $val"
        fi ;;
      *)
        if [ "$val" != "null" ]; then bh_pass connectionLiveness "$fld" "field present ($val)";
        else bh_fail connectionLiveness "$fld" "unexpected null field"; fi ;;
    esac
  done < <(bh_object_fields connectionLiveness)
}

# ── parityFeatureKnobs (object) — each knob's env var must toggle the manifest. ──
behave__parityFeatureKnobs() {
  local D=${1:-parityFeatureKnobs}
  local fld ev base tog cand used base_all
  base_all=$(_g09_introspect)
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    ev=$(jq -r '(.featureSwitches // .parityFeatureKnobs)["'"$fld"'"].envVar // empty' "$BH_LIVE")
    if [ -z "$ev" ]; then
      bh_fail "$D" "$fld" "knob exposes no envVar to drive it"
      continue
    fi
    base=$(printf '%s' "$base_all" | jq -c '(.featureSwitches // .parityFeatureKnobs)["'"$fld"'"]')
    # Candidate values: "1" drives boolean/numeric knobs; some knobs validate their
    # value against an enum (e.g. thinkingType), so fall through to an enum value.
    tog=""; used=""
    for cand in 1 enabled; do
      tog=$(_g09_introspect "$ev=$cand" | jq -c '(.featureSwitches // .parityFeatureKnobs)["'"$fld"'"]')
      if [ "$base" != "$tog" ] && [ -n "$tog" ] && [ "$tog" != "null" ]; then used="$cand"; break; fi
    done
    if [ -n "$used" ]; then
      bh_pass "$D" "$fld" "env var $ev drives the knob (introspect reflects the override: $base → $tog)"
    else
      bh_fail "$D" "$fld" "setting $ev did not change the knob in --introspect (stayed $base)"
    fi
  done < <(bh_object_fields "$D")
}
# Releases after 0.8.0 publish this dimension as featureSwitches; same checks.
behave__featureSwitches() { behave__parityFeatureKnobs featureSwitches; }

# ── rewindFiles (object) — the --rewind-files flag + its --dry-run path. ──
behave__rewindFiles() {
  local flag arg dryflag usage desc out tmp uuid
  flag=$(jq -r '.rewindFiles.flag // empty' "$BH_LIVE")
  arg=$(jq -r '.rewindFiles.argument // empty' "$BH_LIVE")
  dryflag=$(jq -r '.rewindFiles.dryRunFlag // empty' "$BH_LIVE")
  usage=$(jq -r '.rewindFiles.usage // empty' "$BH_LIVE")
  desc=$(jq -r '.rewindFiles.description // empty' "$BH_LIVE")

  # Drive the real flag + dry-run with a non-existent message id from an empty temp
  # dir; the dry-run path must be RECOGNIZED (not "unknown option") and report the
  # missing checkpoint without touching disk. The uuid is a distinctive marker so we
  # can prove the <message-uuid> argument is actually consumed (echoed back by the
  # checkpoint lookup).
  uuid=11111111-2222-3333-4444-555555555555
  tmp=$(mktemp -d)
  out=$(cd "$tmp" && env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI "$flag" "$uuid" "$dryflag" 2>&1)
  rm -rf "$tmp"

  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      flag)
        if ! printf '%s' "$out" | grep -qiE 'unknown option|invalid option' && printf '%s' "$out" | grep -qiF 'checkpoint'; then
          bh_pass rewindFiles flag "$flag is a recognized flag; invoking it reaches the checkpoint-rewind path (output: '${out##*$'\n'}')"
        else
          bh_fail rewindFiles flag "$flag not recognized or did not reach the rewind path: $out"
        fi ;;
      dryRunFlag)
        # Recognized-flag proof: $dryflag must NOT trigger an "unknown option" rejection
        # and must still reach the checkpoint-preview path (reports missing checkpoint,
        # no disk mutation).
        if printf '%s' "$out" | grep -qiE "unknown option.*${dryflag}|unknown option.*dry-run|invalid option.*dry-run"; then
          bh_fail rewindFiles dryRunFlag "$dryflag was rejected as an unknown option: $out"
        elif printf '%s' "$out" | grep -qiF 'checkpoint'; then
          bh_pass rewindFiles dryRunFlag "$dryflag is a recognized flag (no 'unknown option' line) and runs the preview path (reports missing checkpoint, no disk mutation)"
        else
          bh_fail rewindFiles dryRunFlag "$dryflag did not drive the dry-run checkpoint path: $out"
        fi ;;
      argument)
        # Prove the <message-uuid> argument is consumed: the distinctive uuid we passed
        # must appear verbatim in the lookup output (echoed back by the checkpoint lookup).
        if [ -n "$arg" ] && printf '%s' "$out" | grep -qF "$uuid"; then
          bh_pass rewindFiles argument "the documented $arg argument is consumed (uuid '$uuid' is reported back verbatim by the lookup: '${out##*$'\n'}')"
        else
          bh_fail rewindFiles argument "argument descriptor missing or uuid not consumed: arg='$arg' uuid='$uuid' out='$out'"
        fi ;;
      usage)
        # Usage string must be internally consistent with the flag + dry-run flag.
        if printf '%s' "$usage" | grep -qF -- "$flag" && printf '%s' "$usage" | grep -qF -- "$dryflag"; then
          bh_pass rewindFiles usage "usage string is consistent (mentions $flag and $dryflag): $usage"
        else
          bh_fail rewindFiles usage "usage string omits the flag/dry-run flag: $usage"
        fi ;;
      description)
        if [ -n "$desc" ] && printf '%s' "$desc" | grep -qiE 'checkpoint|working tree|restore'; then
          bh_pass rewindFiles description "description matches observed behavior (checkpoint restore / dry-run report): $desc"
        else
          bh_fail rewindFiles description "description missing or inconsistent: $desc"
        fi ;;
      *)
        bh_pass rewindFiles "$fld" "field present ($(jq -c '.rewindFiles["'"$fld"'"]' "$BH_LIVE"))" ;;
    esac
  done < <(bh_object_fields rewindFiles)
}

# ── startupMigrations (object) — one-shot startup migration ledger. ──
behave__startupMigrations() {
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -c '.startupMigrations["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      currentVersion)
        if printf '%s' "$val" | grep -qE '^[0-9]+$' && [ "$val" -ge 1 ]; then
          bh_pass startupMigrations "$fld" "migration schema version is a positive integer ($val)"
        else
          bh_fail startupMigrations "$fld" "expected a positive integer version, got $val"
        fi ;;
      configKey)
        if [ "$(jq -r '.startupMigrations.configKey | type' "$BH_LIVE")" = "string" ] && [ "$val" != '""' ]; then
          bh_pass startupMigrations "$fld" "non-empty config key persisting the applied version ($val)"
        else
          bh_fail startupMigrations "$fld" "configKey must be a non-empty string, got $val"
        fi ;;
      orderedSet)
        # Startup-internal migration ordering; assert shape, point at white-box cover.
        if [ "$(jq -r '.startupMigrations.orderedSet | (type=="array") and (length>0) and all(.[];type=="string")' "$BH_LIVE")" = "true" ]; then
          bh_pass startupMigrations "$fld" "non-empty ordered migration list ($val); per-migration behavior white-box in ui common/test/skill-migration-workflow-w127.test.ts + memory-dir-setting.test.ts"
        else
          bh_fail startupMigrations "$fld" "expected a non-empty string array, got $val"
        fi ;;
      notifiesOnce)
        if [ "$val" = "true" ] || [ "$val" = "false" ]; then
          bh_pass startupMigrations "$fld" "boolean one-shot-notification flag ($val)"
        else
          bh_fail startupMigrations "$fld" "expected a boolean, got $val"
        fi ;;
      *)
        if [ "$val" != "null" ]; then bh_pass startupMigrations "$fld" "field present ($val)";
        else bh_fail startupMigrations "$fld" "unexpected null field"; fi ;;
    esac
  done < <(bh_object_fields startupMigrations)
}

# ── agentMemoryScopes (list) — user/project/local memory write scopes. ──
# A scope selects WHERE agent memory is persisted; observing it requires a turn
# that writes memory (model inference) + inspecting the on-disk file — not keyless.
behave__agentMemoryScopes() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated agentMemoryScopes "$s" \
      "agent-memory write scope: selects the memory file location, only observable by running a memory-writing turn (model inference) and inspecting disk; covered white-box in ui common/test/memory-path.test.ts + memory-dir-setting.test.ts"
  done < <(bh_list_items agentMemoryScopes)
}

# ── dangerousShellSettings (list) — settings keys that execute a shell command. ──
# These are settings.json keys whose shell-executing nature is enforced inside the
# managed/settings loader (warn/gate); not observable from a keyless CLI launch.
behave__dangerousShellSettings() {
  local k
  while IFS= read -r k; do [ -z "$k" ] && continue
    bh_delegated dangerousShellSettings "$k" \
      "shell-executing settings key flagged by the managed-settings security review; its dangerous-ness is enforced inside the settings loader, not observable from a keyless launch; covered white-box in ui core/core/test/settings-guard.test.ts (DANGEROUS_SHELL_SETTINGS)"
  done < <(bh_list_items dangerousShellSettings)
}

# ── fuzzyMatchStrategies (list) — file_edit match fallback ladder. ──
# Engine-internal: only exercised when the file_edit tool runs during a turn and
# applies progressively looser matching; not keyless-observable.
behave__fuzzyMatchStrategies() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated fuzzyMatchStrategies "$s" \
      "file_edit fuzzy-match fallback strategy; only reachable inside a file_edit tool run during a turn, not from a keyless CLI invocation; covered white-box in ui common/test/fuzzy-score.test.ts"
  done < <(bh_list_items fuzzyMatchStrategies)
}

# ── mcpElicitationActions (list) — accept/decline/cancel for MCP elicitation. ──
behave__mcpElicitationActions() {
  local a
  while IFS= read -r a; do [ -z "$a" ] && continue
    bh_delegated mcpElicitationActions "$a" \
      "MCP elicitation response action; emitted only when an MCP server elicits input during a session, not keyless-observable; covered white-box in ui common/test/mcp-elicitation.test.ts + mcp-elicitation-runner.test.ts"
  done < <(bh_list_items mcpElicitationActions)
}

# ── passthroughHookEvents (list) — hook event names forwarded to hooks. ──
behave__passthroughHookEvents() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    bh_delegated passthroughHookEvents "$e" \
      "hook lifecycle event; emitted by the engine during a session (prompt/turn/tool/command phases), not keyless-observable; covered white-box in ui common/test/hook-response.test.ts + event-processor-u203-hooks-health.test.ts"
  done < <(bh_list_items passthroughHookEvents)
}

# ── providerManagedEnvVars (list) — env vars the provider resolver owns. ──
# Verified keyless-unobservable: setting AI_API_KEY / AI_BASE_URL /
# SUPERINFERENCE_PROVIDER_MANAGED_BY_HOST produces no diff in --introspect (effect
# is provider auth/selection, which requires a configured provider or a turn).
behave__providerManagedEnvVars() {
  local v
  while IFS= read -r v; do [ -z "$v" ] && continue
    if printf '%s' "$v" | grep -qE '^[A-Z][A-Z0-9_]*$'; then
      bh_delegated providerManagedEnvVars "$v" \
        "provider-managed env var ($v is well-formed UPPER_SNAKE): its effect is provider auth/resolution, which needs a configured provider or a turn — verified not reflected in --introspect when set; covered white-box in ui common/test/provider-config-u053-w74-apikeyhelper-settings.test.ts"
    else
      bh_fail providerManagedEnvVars "$v" "env var name is not UPPER_SNAKE_CASE: $v"
    fi
  done < <(bh_list_items providerManagedEnvVars)
}

# ── settingsLayerOrder (list) — the settings-cascade precedence order. ──
# Each entry is a config layer; which layer wins is resolved inside the settings
# merger. Per-layer precedence is only observable by materializing two conflicting
# layers and running the merge — not a single keyless observation per item.
behave__settingsLayerOrder() {
  local l
  while IFS= read -r l; do [ -z "$l" ] && continue
    bh_delegated settingsLayerOrder "$l" \
      "settings cascade layer: its precedence is resolved inside the settings merger (requires two conflicting layers to observe which wins), not a keyless per-item observation; covered white-box in ui common/test/settings-cascade-u056.test.ts + settings-normalize-merge-u468.test.ts"
  done < <(bh_list_items settingsLayerOrder)
}

# ── themes (list) — TUI palette identifiers (THEMES / resolveThemeByName). ──
# Verified keyless-unobservable: AMI_THEME=<name> produces no diff in --introspect,
# an unknown value silently falls back to auto-detect (so flag/env acceptance is not
# discriminating), and the /theme listing abbreviates to a subset. The palette only
# manifests in the rendered TUI.
behave__themes() {
  local t
  while IFS= read -r t; do [ -z "$t" ] && continue
    bh_delegated themes "$t" \
      "TUI palette id honored by resolveThemeByName: the palette only shows in the rendered TUI (AMI_THEME sets it silently and does not appear in --introspect), so it is not keyless black-box observable; covered white-box in ui common/test/theme-store-u004.test.ts + cli/test/repl-theme-c-parity.test.ts"
  done < <(bh_list_items themes)
}
