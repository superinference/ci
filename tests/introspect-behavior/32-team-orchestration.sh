#!/bin/bash
# Behavioral handler for `teamOrchestration`: how a leader runs a team (board, budget, watchdogs, wake ramp,
# mail delivery, review gate). What the released binary can show without a model is checked here: the review-gate
# flags and --export-prompts are real flags (and --export-prompts writes the prompt set). Everything that happens while a team runs — thresholds, retries, ramp delays — is only
# observable inside an engine, and is delegated to the ui tests that drive an Engine through it.

behave__teamOrchestration() {
  local fld missing t f dir
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      board)
        bh_delegated teamOrchestration "$fld" "the board tools are deferred and registered only once a team exists, so the binary's tool list never shows them; the manifest's list is pinned to the registered tools by common/test/team-introspection.test.ts" ;;
      reviewGate)
        missing=""
        while IFS= read -r f; do
          $AMI --help 2>/dev/null | grep -qE -- "^\s+${f}( |$)" || missing="$missing $f"
        done < <(jq -r '.teamOrchestration.reviewGate.flags[]' "$BH_LIVE")
        [ -z "$missing" ] && bh_pass teamOrchestration "$fld" "every review-gate flag the manifest names is listed by --help" \
          || bh_fail teamOrchestration "$fld" "review-gate flags missing from --help:$missing" ;;
      exportPromptsFlag)
        f=$(jq -r '.teamOrchestration.exportPromptsFlag' "$BH_LIVE")
        dir=$(mktemp -d -t bh-export-XXXXXX)
        # shellcheck disable=SC2086
        if timeout 120 $AMI "$f" "$dir" >/dev/null 2>&1 && [ "$(find "$dir" -type f | wc -l)" -gt 0 ]; then
          bh_pass teamOrchestration "$fld" "$f <dir> writes the rendered prompt set ($(find "$dir" -type f | wc -l) files)"
        else
          bh_fail teamOrchestration "$fld" "$f <dir> wrote no prompt files"
        fi
        rm -rf "$dir" ;;
      activation)
        bh_delegated teamOrchestration "$fld" "a leader that stays inert until a teammate exists is only observable from inside an engine; owned by common/test/team-orchestration-integration.test.ts" ;;
      budget)
        bh_delegated teamOrchestration "$fld" "the team cap and its warn/grace fractions apply while a team spends; owned by common/test/team-budget.test.ts" ;;
      policies)
        bh_delegated teamOrchestration "$fld" "silence/idle watchdogs and deadline landing fire during a long team run; owned by common/test/team-orchestration.test.ts" ;;
      wakeRamp)
        bh_delegated teamOrchestration "$fld" "the stagger between teammate wake-ups is internal scheduling; owned by common/test/wake-ramp.test.ts" ;;
      delivery)
        bh_delegated teamOrchestration "$fld" "mailbox retry and dead-lettering happen inside the engine's delivery loop; owned by common/test/mailbox-delivery-policy.test.ts" ;;
      headlessStrippedTools)
        bh_delegated teamOrchestration "$fld" "the tools removed from a headless teammate's tool list are only visible in a request to a model; owned by common/test/e2e-headless-tools-removed.test.ts" ;;
      mcpToolPolicy)
        bh_delegated teamOrchestration "$fld" "per-server MCP tool exposure is applied when a server connects; owned by common/test/mcp-tool-policy.test.ts" ;;
      *)
        bh_fail teamOrchestration "$fld" "no behavior check for this field — add one to tests/introspect-behavior/32-team-orchestration.sh" ;;
    esac
  done < <(bh_object_fields teamOrchestration)
}
