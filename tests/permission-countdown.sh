#!/bin/bash
# FRITO CI — Permission prompt auto-answer and its countdown (interactive TUI over a PTY)
#
# Drives the RELEASED binary against a local mock model (tests/permission-countdown.py):
# the model asks to run `touch <file>`, which needs permission, and nobody answers.
#   • allow (default answer): the card counts down ("Auto-allow in 0:08 …"), the
#     command runs when it ends, the transcript says so, the turn completes.
#   • deny: the card counts down, the command never runs, the turn completes.
#   • engaged: a key stops the countdown ("Timer stopped"), nothing is answered for
#     the user, and their own "y" runs the command.
#   • off: no countdown, the prompt waits.
#   • detached: an `ask` run has nobody to ask and is denied at once, never waiting.
# No provider key needed. A binary whose --introspect has no `permissionAutoAnswer`
# predates the countdown: only the answers themselves are checked then.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

echo ""
echo "$(bold 'FRITO Permission Auto-Answer — countdown on the permission card (PTY)')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"
echo "$(dim "Binary: $AMI")"
echo ""

section "Prerequisites"
if ! command -v python3 &>/dev/null; then
  fail "prereq/python3" "python3 drives the PTY and the mock model"
  summary; exit 1
fi
pass "prereq/python3: available"

MODE="--countdown"
INTRO_HOME="$(mktemp -d)"
trap 'rm -rf "$INTRO_HOME"' EXIT
if ( cd "$INTRO_HOME" && env -i PATH="$PATH" HOME="$INTRO_HOME" LANG=C.UTF-8 TERM=dumb SI_NO_SPLASH=1 NODE_NO_WARNINGS=1 \
      $AMI --introspect 2>/dev/null ) | jq -e '.permissionAutoAnswer' >/dev/null 2>&1; then
  pass "introspect/permissionAutoAnswer: present (countdown checks enabled)"
else
  MODE="--no-countdown"
  skip "introspect/permissionAutoAnswer: absent — installed binary predates the countdown; checking the answers only"
fi

section "Unanswered permission prompts"
while IFS= read -r line; do
  status="${line%% *}"
  rest="${line#* }"
  name="${rest%%$'\t'*}"
  detail=""
  [[ "$rest" == *$'\t'* ]] && detail="${rest#*$'\t'}"
  case "$status" in
    PASS) pass "$name" ;;
    FAIL) fail "$name" "$detail" ;;
    SKIP) skip "$name: $detail" ;;
    *) echo "$line" ;;
  esac
done < <(timeout 600 python3 -I "$SCRIPT_DIR/permission-countdown.py" "$AMI" "$MODE" 2>&1 || echo "FAIL driver"$'\t'"the PTY driver exited with an error")

summary
