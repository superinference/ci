#!/usr/bin/env python3
"""Engine events that only happen with a person at the keyboard, tested on the binary.

A detached run refuses AskUserQuestion (nobody can answer) and the plan-mode exit
approval prompt, so these drive the interactive TUI over a real PTY against the local
mock model (no key), answer like a person would, and check both what the screen shows
and what the model is told next.

  AMI="ami" python3 tests/interactive-events.py [case ...]

Prints one PASS/FAIL line per case, then one per engine event it proves:
  engineEvents/user_question     — a question is shown, answered and cancelled
  engineEvents/plan_mode_changed — leaving plan mode is approved / declined
  engineEvents/skill_improvement — /skill improve proposes edits to a project skill
"""
import json
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from ami_harness import AMI, MockModel, emit, text, tool  # noqa: E402
from ami_tui import start_tui, submit  # noqa: E402

# Keys that commit an answer are ignored for a moment after a prompt opens (so a stray
# Enter cannot answer it); wait past that before pressing them.
PROMPT_SETTLE = 1.0

QUESTION = {"question": "Which color should the badge use?", "header": "Color",
            "options": [{"label": "Crimson", "description": "a red"}, {"label": "Teal", "description": "a blue-green"}]}


def tool_results(mock):
    """Every tool result the model has been sent so far."""
    out = []
    for req in mock.main_requests:
        for m in req.get("messages") or []:
            if m.get("role") == "tool":
                c = m.get("content")
                out.append(c if isinstance(c, str) else json.dumps(c))
    return out


def wait_result(mock, needle, timeout=30):
    end = time.time() + timeout
    while time.time() < end:
        hits = [r for r in tool_results(mock) if needle in r]
        if hits:
            return hits[0]
        time.sleep(0.3)
    return None


def status_line(tui):
    lines = [l for l in tui.screen.text().splitlines() if l.strip()]
    return lines[-1] if lines else ""


def case_question_answer():
    with MockModel() as m:
        m.script = [tool("AskUserQuestion", questions=[QUESTION]), text("noted")]
        s = start_tui(AMI, m)
        if s is None:
            return False, "the TUI never reached its input line"
        with s:
            submit(s.tui, f"ask me {m.marker}")
            if not s.tui.wait_screen(r"Which color should the badge use", 60):
                return False, "the question was never shown"
            if not s.tui.wait_screen(r"2\.\s+Teal", 5):
                return False, "the options were not listed"
            time.sleep(PROMPT_SETTLE)
            s.tui.write("2")
            got = wait_result(m, "User answered")
            if got is None:
                return False, "the model never received an answer"
            if "Teal" not in got:
                return False, f"the model got the wrong answer: {got[:120]}"
            return True, ""


def case_question_cancel():
    with MockModel() as m:
        m.script = [tool("AskUserQuestion", questions=[QUESTION]), text("ok, skipping")]
        s = start_tui(AMI, m)
        if s is None:
            return False, "the TUI never reached its input line"
        with s:
            submit(s.tui, f"ask me {m.marker}")
            if not s.tui.wait_screen(r"Which color should the badge use", 60):
                return False, "the question was never shown"
            time.sleep(PROMPT_SETTLE)
            s.tui.write("\x1b")
            # Esc cancels the question (and the turn): the picker closes, the input
            # line comes back, and no option is ever recorded as the answer.
            if not s.tui.wait_screen(r"Type / for commands", 30):
                return False, "the input line did not come back after Esc"
            if s.tui.wait_screen(r"Which color should the badge use", 1):
                return False, "the question stayed on screen after Esc"
            if any("User answered" in r for r in tool_results(m)):
                return False, f"Esc recorded an answer: {tool_results(m)[0][:120]}"
            return True, ""


def plan_exit(choice):
    """Start in plan mode, let the model ask to leave it, answer `choice` (1-based)."""
    with MockModel() as m:
        m.script = [tool("plan_mode", action="exit", plan="1. edit the file\n2. run the tests"), text("next step")]
        s = start_tui(AMI, m, args=["--permission-mode", "plan"])
        if s is None:
            return None, "the TUI never reached its input line"
        with s:
            if "plan" not in status_line(s.tui):
                return None, f"the session did not start in plan mode: {status_line(s.tui)!r}"
            submit(s.tui, f"plan it {m.marker}")
            if not s.tui.wait_screen(r"Approve leaving the", 60):
                return None, "no approval prompt for leaving plan mode"
            time.sleep(PROMPT_SETTLE)
            s.tui.write(str(choice))
            end = time.time() + 30
            while time.time() < end and len(m.main_requests) < 2:
                s.tui.pump(0.3)
            s.tui.wait_screen(r"Type / for commands", 15)
            return (status_line(s.tui), tool_results(m)), ""


def case_plan_approve():
    out, err = plan_exit(2)  # "Yes, exit plan mode"
    if out is None:
        return False, err
    status, results = out
    if "plan" in status:
        return False, f"still in plan mode after approving: {status!r}"
    if not results or "not in plan mode" in results[0]:
        return False, f"the model was not told it left plan mode: {results[:1]}"
    return True, ""


def case_plan_keep():
    out, err = plan_exit(5)  # "No, keep planning"
    if out is None:
        return False, err
    status, results = out
    if "plan" not in status:
        return False, f"left plan mode although the user declined: {status!r}"
    if not results:
        return False, "the model was not told the user declined"
    return True, ""


SKILL_MD = """---
name: ci-format
description: Format the CI report the team's way
---

# CI format

1. Put the summary first.
"""


def case_skill_improve():
    """/skill improve --preview proposes edits to a project skill; the notice reaches the
    transcript at the next turn."""
    def reply(req):
        if "You edit skill definition files" in json.dumps(req.get("messages")):  # the rewrite call
            return text("<updated_file>\n" + SKILL_MD + "2. List failing jobs before passing ones.\n</updated_file>")
        if "<updates>" in json.dumps(req.get("messages")):  # the improvement side call
            return text('<updates>[{"section": "new step", "change": "List failing jobs before passing ones", '
                        '"reason": "the user asked for failures first"}]</updates>')
        return text("ok")
    with MockModel() as m:
        m.script = [reply] * 12
        m.background = reply
        s = start_tui(AMI, m, files={".ami/skills/ci-format/SKILL.md": SKILL_MD})
        if s is None:
            return False, "the TUI never reached its input line"
        with s:
            submit(s.tui, f"always list failing jobs first in the report {m.marker}")
            if not s.tui.wait_screen(r"Type / for commands", 60):
                return False, "the first turn never finished"
            submit(s.tui, "/skill improve --preview ci-format")
            if not s.tui.wait_screen(r"Proposed 1 improvement for \"ci-format\"", 60):
                return False, "the preview never showed the proposed update"
            if not s.tui.wait_screen(r"1: Apply", 30):
                return False, "no apply/dismiss choice was offered"
            time.sleep(PROMPT_SETTLE)
            s.tui.write("1")
            skill_file = os.path.join(s.proj, ".ami", "skills", "ci-format", "SKILL.md")
            end = time.time() + 60
            while time.time() < end and "failing jobs" not in open(skill_file).read():
                s.tui.pump(0.5)
            if "failing jobs" not in open(skill_file).read():
                if os.environ.get("IE_DEBUG"):
                    print(s.tui.screen.text()[-1800:], file=sys.stderr)
                    print("REQS", [json.dumps(r.get("messages"))[:160] for r in m.requests][-4:], file=sys.stderr)
                return False, "applying did not write the update into the skill file"
            s.tui.wait_screen(r"Type / for commands", 30)
            submit(s.tui, f"thanks {m.marker}")
            if not s.tui.wait_for(r"skill improvement \w+ for ci-format", 60):
                if os.environ.get("IE_DEBUG"):
                    print(s.tui.screen.text()[-2500:], file=sys.stderr)
                return False, "no skill improvement notice after the next turn"
            return True, ""


CASES = {
    "question-answer": case_question_answer,
    "question-cancel": case_question_cancel,
    "plan-approve": case_plan_approve,
    "plan-keep": case_plan_keep,
    "skill-improve": case_skill_improve,
}
EVENTS = {
    "user_question": ["question-answer", "question-cancel"],
    "plan_mode_changed": ["plan-approve", "plan-keep"],
    "skill_improvement": ["skill-improve"],
}


def main():
    wanted = sys.argv[1:] or list(CASES)
    results = {}
    for name in wanted:
        try:
            ok, detail = CASES[name]()
        except Exception as e:  # a crashed case is a failure, never a skip
            ok, detail = False, f"{type(e).__name__}: {e}"
        results[name] = ok
        emit("PASS" if ok else "FAIL", f"interactive/{name}", detail)
    for event, cases in EVENTS.items():
        if all(c in results for c in cases):
            bad = [c for c in cases if not results[c]]
            emit("FAIL" if bad else "PASS", f"engineEvents/{event}", f"failed: {', '.join(bad)}" if bad else "")
    sys.exit(0 if all(results.values()) else 1)


if __name__ == "__main__":
    main()
