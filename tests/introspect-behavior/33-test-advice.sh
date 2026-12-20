#!/bin/bash
# Behavioral handler for `testAdvice`: when ami nudges the model to run tests, and how it yields to the user.
# Whether a nudge is sent depends on a live run (edits without verification, repeated reads) and on how the
# user's own message is read, so none of it is observable from the binary without a model; the manifest's
# own consistency is checked, and each field is delegated to the ui test that drives it.

behave__testAdvice() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      interactiveSessions)
        bh_delegated testAdvice "$fld" "an interactive session never gets a run-the-tests nudge; observable only in the prompt/events of a live turn; owned by common/test/e2e-test-advice-guardrail.test.ts" ;;
      autonomousRuns)
        bh_delegated testAdvice "$fld" "the nudge triggers (edits without verification, repeated reads without a test run) are detected during a detached turn; owned by common/test/e2e-test-advice-guardrail.test.ts" ;;
      yieldsToUserInstruction|userInstructionExamples)
        bh_delegated testAdvice "$fld" "how the user's own words switch the nudge off is decided on a submitted message inside the engine; owned by common/test/user-test-preference.test.ts" ;;
      *)
        bh_fail testAdvice "$fld" "no behavior check for this field — add one to tests/introspect-behavior/33-test-advice.sh" ;;
    esac
  done < <(bh_object_fields testAdvice)
}
