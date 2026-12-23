#!/bin/bash
# Behavioral handler for the permission auto-answer (`permissionAutoAnswer`). The
# settings fields are checked by changing the knob each one names and reading back
# what the released binary reports for a clean project; `countdown` and `appliesTo`
# by driving the real TUI over a PTY against a local mock model
# (tests/permission-countdown.py, also run in full by tests/permission-countdown.sh).

_paa_introspect() {  # $1 = project dir, $2.. = extra env assignments → the permissionAutoAnswer object
  local proj="$1"; shift
  # shellcheck disable=SC2086
  ( cd "$proj" && timeout 60 env -i PATH="$PATH" HOME="$BH_PAA_HOME" $ENV_BASE "$@" $AMI --introspect 2>/dev/null ) \
    | jq -c '.permissionAutoAnswer // empty' 2>/dev/null
}

_paa_pair() { jq -r '"\(.answer)/\(.seconds)"' <<<"$1" 2>/dev/null; }

behave__permissionAutoAnswer() {
  local root proj cfgproj fld out got a min max ckey aenv senv want drv missing
  root=$(mktemp -d -t bh-paa-XXXXXX)
  BH_PAA_HOME="$root/home"; proj="$root/project"; cfgproj="$root/configured"
  mkdir -p "$BH_PAA_HOME" "$proj" "$cfgproj/.ami"
  ckey=$(jq -r .permissionAutoAnswer.configKey "$BH_LIVE")
  aenv=$(jq -r .permissionAutoAnswer.answerEnv "$BH_LIVE")
  senv=$(jq -r .permissionAutoAnswer.secondsEnv "$BH_LIVE")
  min=$(jq -r .permissionAutoAnswer.minSeconds "$BH_LIVE")
  max=$(jq -r .permissionAutoAnswer.maxSeconds "$BH_LIVE")
  jq -n --arg k "$ckey" '{($k): {answer: "deny", seconds: 45}}' > "$cfgproj/.ami/config.json"
  local clean; clean=$(_paa_introspect "$proj")
  drv=""  # the PTY driver's output, run once on first need

  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      answer|seconds|default)
        want=$(jq -r '.permissionAutoAnswer.default | "\(.answer)/\(.seconds)"' "$BH_LIVE")
        got=$(_paa_pair "$clean")
        [ -n "$got" ] && [ "$got" = "$want" ] && bh_pass permissionAutoAnswer "$fld" "a project with no setting reports the default $want" \
          || bh_fail permissionAutoAnswer "$fld" "clean project reports '$got', expected the default '$want'" ;;
      answers)
        missing=""
        while IFS= read -r a; do
          got=$(_paa_pair "$(_paa_introspect "$proj" "$aenv=$a")")
          [ "${got%%/*}" = "$a" ] || missing="$missing $a(got ${got%%/*})"
        done < <(jq -r '.permissionAutoAnswer.answers[]' "$BH_LIVE")
        got=$(_paa_pair "$(_paa_introspect "$proj" "$aenv=sometimes")")
        [ "${got%%/*}" = "$(jq -r .permissionAutoAnswer.default.answer "$BH_LIVE")" ] || missing="$missing invalid-value-not-ignored(got ${got%%/*})"
        [ -z "$missing" ] && bh_pass permissionAutoAnswer "$fld" "each listed answer takes effect via $aenv; an unknown one is ignored" \
          || bh_fail permissionAutoAnswer "$fld" "answers not honored:$missing" ;;
      minSeconds|maxSeconds)
        local lo hi below
        lo=$(_paa_pair "$(_paa_introspect "$proj" "$senv=$min")")
        hi=$(_paa_pair "$(_paa_introspect "$proj" "$senv=$((max * 100))")")
        below=$(_paa_pair "$(_paa_introspect "$proj" "$senv=$((min - 1))")")
        if [ "${lo#*/}" = "$min" ] && [ "${hi#*/}" = "$max" ] \
           && [ "${below#*/}" = "$(jq -r .permissionAutoAnswer.default.seconds "$BH_LIVE")" ]; then
          bh_pass permissionAutoAnswer "$fld" "$min s is accepted, larger values cap at $max s, below $min falls back to the default"
        else
          bh_fail permissionAutoAnswer "$fld" "min=$lo cap=$hi below-min=$below"
        fi ;;
      configKey)
        got=$(_paa_pair "$(_paa_introspect "$cfgproj")")
        [ "$got" = "deny/45" ] && bh_pass permissionAutoAnswer "$fld" "a project's .ami/config.json $ckey takes effect" \
          || bh_fail permissionAutoAnswer "$fld" "configured deny/45 but the binary reports '$got'" ;;
      answerEnv|secondsEnv)
        got=$(_paa_pair "$(_paa_introspect "$cfgproj" "$aenv=allow" "$senv=9")")
        [ "$got" = "allow/9" ] && bh_pass permissionAutoAnswer "$fld" "$aenv / $senv override the project's $ckey" \
          || bh_fail permissionAutoAnswer "$fld" "env allow/9 over config deny/45 gave '$got'" ;;
      countdown|appliesTo)
        if [ -z "$drv" ]; then
          drv=$(timeout 300 python3 -I "$SCRIPT_DIR/permission-countdown.py" "$AMI" --countdown --only allow,engaged,detached 2>&1 || true)
        fi
        if [ "$fld" = countdown ]; then
          missing=""
          for c in allow/countdown-shown allow/countdown-ticks allow/transcript-notice engaged/timer-stopped-shown engaged/not-auto-answered; do
            grep -qx "PASS $c" <<<"$drv" || missing="$missing $c"
          done
          [ -z "$missing" ] && bh_pass permissionAutoAnswer "$fld" "the TUI card counts down, any key stops it, and the transcript records the auto-answer" \
            || bh_fail permissionAutoAnswer "$fld" "PTY checks failed:$missing ($(grep -E '^FAIL' <<<"$drv" | head -3 | tr '\n' ';' | cut -c1-300))"
        else
          missing=""
          jq -e '.permissionAutoAnswer.appliesTo | index("tui") != null' "$BH_LIVE" >/dev/null || missing="$missing tui-not-listed"
          jq -e '.permissionAutoAnswer.appliesTo | index("detached") == null' "$BH_LIVE" >/dev/null || missing="$missing detached-listed"
          grep -qx "PASS allow/command-ran" <<<"$drv" || missing="$missing tui-auto-allow"
          grep -qx "PASS detached/denied-without-waiting" <<<"$drv" || missing="$missing detached-waited"
          # Prompts routed into the TUI from subagents / the leader bridge cannot be produced
          # by a released binary on demand; they are driven through a real Engine in
          # common/test/leader-permission-bridge.test.ts.
          if [ -n "$missing" ]; then
            bh_fail permissionAutoAnswer "$fld" "$missing"
          else
            bh_pass permissionAutoAnswer "$fld" "a TUI prompt is auto-answered; a detached run never waits on one (not listed)"
          fi
        fi ;;
      questions)
        # A question card needs a model that asks one (ask_user_question), which a keyless binary cannot be made to do.
        bh_delegated permissionAutoAnswer "$fld" "a question card counts down and, when the answer is allow, picks its (Recommended) option; needs a model that asks, so it is driven over a PTY with a mock model in cli/test/e2e-pty-question-auto-answer.test.ts" ;;
      *)
        bh_fail permissionAutoAnswer "$fld" "new permissionAutoAnswer field without a behavioral check — add one here" ;;
    esac
  done < <(bh_object_fields permissionAutoAnswer)
  rm -rf "$root"
}
