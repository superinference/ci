#!/bin/bash
# Behavioral handler for `prerequisites`: what ami tracks and reports when a tool it needs (ripgrep, a
# language server) could not be set up. The released binary shows two things without a model: the manifest
# itself, and the /doctor surface, which is driven here with ripgrep off PATH and automatic install off —
# the exact situation the dimension describes. The states a real install attempt moves through, and the
# surfaces that need an engine turn (the tool-result note, the TUI flash, the detached stderr line), are
# delegated to the ui end-to-end test that runs the production bundle against a mock model.

_pre_doctor() {  # $1 = project dir, $2 = home, $3 = bin dir without rg → the /doctor checks as JSON lines
  local first; first="${AMI%% *}"
  # shellcheck disable=SC2086
  ( cd "$1" && timeout 120 env -i PATH="$3" HOME="$2" AMI_RIPGREP_AUTO_INSTALL=0 AMI_SANDBOX=off \
      AI_API_KEY=x AI_BASE_URL=http://127.0.0.1:9/v1 AI_MODEL=m $AMI --prompt hi --run-command /doctor \
      --max-turns 1 --output-format json 2>/dev/null ) \
    | jq -c '.runCommandResults[0].data.checks[]?' 2>/dev/null
}

behave__prerequisites() {
  local root bin b path fld checks rg fix
  root=$(mktemp -d -t bh-prereq-XXXXXX); mkdir -p "$root/project" "$root/home" "$root/bin"
  bin="$root/bin"
  # the basics the binary and git need, and nothing that provides ripgrep
  for b in node env sh bash cat ls mkdir jq timeout git "${AMI%% *}"; do
    path=$(command -v "$b" 2>/dev/null) && [ -x "$path" ] && ln -sf "$path" "$bin/$(basename "$path")"
  done
  checks=$(_pre_doctor "$root/project" "$root/home" "$bin")
  rg=$(jq -c 'select(.name=="ripgrep")' <<<"$checks")
  fix=$(jq -r '.fix // ""' <<<"$rg")

  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      tracked)
        if [ -n "$rg" ] && jq -e 'select(.name|test("^lsp"))' <<<"$checks" >/dev/null 2>&1 \
           && jq -e '.prerequisites.reportedOn | any(test("/doctor"))' "$BH_LIVE" >/dev/null; then
          bh_pass prerequisites "$fld" "/doctor reports ripgrep and the language-server check, and the manifest lists /doctor among the surfaces"
        else
          bh_fail prerequisites "$fld" "/doctor shows no ripgrep check or no lsp check (ripgrep: '${rg:-none}')"
        fi ;;
      fixHint)
        if [ "$(jq -r '.status' <<<"$rg")" = warn ] && grep -Eq "(apt|dnf|brew|pacman|apk|winget|choco|scoop).*ripgrep|ripgrep.*(apt|dnf|brew)" <<<"$fix"; then
          bh_pass prerequisites "$fld" "with ripgrep missing /doctor warns and names the install command for this platform"
        else
          bh_fail prerequisites "$fld" "/doctor ripgrep check gave status '$(jq -r '.status' <<<"$rg")' and fix '${fix:0:120}'"
        fi ;;
      problemStates)
        if jq -e '.prerequisites as $p | ($p.problemStates | length > 0) and ($p.problemStates | all(. as $s | $p.states | index($s) != null))
                  and (["ok","installing","installed"] | all(. as $s | $p.problemStates | index($s) == null))' "$BH_LIVE" >/dev/null \
           && [ "$(jq -r '.status' <<<"$rg")" = warn ]; then
          bh_pass prerequisites "$fld" "the problem states are a subset of the states, exclude ok/installing/installed, and a missing tool shows as a /doctor warning"
        else
          bh_fail prerequisites "$fld" "problemStates is inconsistent with states, or a missing ripgrep is not shown as a warning"
        fi ;;
      states)
        bh_delegated prerequisites "$fld" "the states are entered while an install runs inside the engine (installing → installed/failed), not from a command; owned by common/test/prerequisite-report.test.ts" ;;
      reportedOn)
        bh_delegated prerequisites "$fld" "the tool-result note, TUI flash and detached stderr line need an engine turn against a model; owned by cli/test/e2e-prerequisite-visibility.test.ts (the /doctor surface is checked under tracked)" ;;
      *)
        bh_fail prerequisites "$fld" "no behavior check for this field — add one to tests/introspect-behavior/30-prerequisites.sh" ;;
    esac
  done < <(bh_object_fields prerequisites)
  rm -rf "$root"
}
