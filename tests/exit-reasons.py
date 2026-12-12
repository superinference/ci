#!/usr/bin/env python3
"""Every advertised exit reason, reached through the binary against a local mock model.

For each reason a detached run is driven into it (a limit, a failing model, a hook, a
signal, a stalled bug fix, the stop policy). The check is the final `done` event's
`exitReason` in the jsonl stream and the process exit code.

Usage: AMI="ami" python3 -I tests/exit-reasons.py [reason ...]
Prints one PASS|FAIL exitReasons/<reason> line per reason.
"""
import json
import os
import signal
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from ami_harness import MockModel, emit, hang, http_error, run_detached, text, tool  # noqa: E402

YOLO = ["--yolo"]
BUGFIX = ["--config", json.dumps({"taskType": "bugfix"})]
# Reported with each tool call so a priced model crosses a $0.01 cap on the first turn.
BIG_USAGE = {"prompt_tokens": 2_000_000, "completion_tokens": 1_000_000, "total_tokens": 3_000_000}
README = {"README.md": "hi"}

CASES = {
    "completed": dict(script=[text("hi")], code=0),
    "max_turns": dict(script=[tool("bash", command="echo 1")] * 5 + [text("x")],
                      args=YOLO + ["--max-turns", "1"], code=3),
    "error": dict(script=[http_error(400, "bad request")] * 3, code=1),
    "max_steps": dict(script=[tool("bash", command="echo 1")] * 5 + [text("x")],
                      args=YOLO + ["--config", json.dumps({"maxSteps": 1})], code=5),
    "session_timeout": dict(script=[tool("bash", command="sleep 2")] * 3 + [text("x")],
                            args=YOLO + ["--config", json.dumps({"maxSessionMs": 500})], code=1),
    "budget_exceeded": dict(script=[tool("bash", _usage=BIG_USAGE, command="echo 1")] * 3 + [text("x")],
                            args=YOLO + ["--max-cost", "0.01"], env={"AI_MODEL": "gpt-4o"}, code=4),
    # distinct commands: identical repeats are blocked by the loop guard, which is not an error
    "consecutive_errors": dict(script=[tool("bash", command=f"echo try {i}; exit 3") for i in range(14)] + [text("x")],
                               args=YOLO, code=1),
    "usage_limit_watchdog": dict(script=[http_error(429, "rate limit exceeded", {"retry-after": "86400"},
                                                    "rate_limit_error")] * 6, code=1),
    "context_too_small": dict(script=[text("x")] * 3, model_info={"context_length": 3000}, code=1),
    "hook_denied": dict(script=[text("x")], code=1,
                        files={"~/.ami/hooks.json": {"UserPromptSubmit": [{"matcher": "*", "hooks": [
                            {"type": "command", "command": "echo nope >&2; exit 2"}]}]}}),
    # Ctrl+C while the model is answering
    "abort": dict(script=[hang(30), text("x")], args=YOLO, signal_after=(3, signal.SIGINT), code=130,
                  json_result={"exitReason": "abort", "ok": False}),
    # bug-fix runs that never edit
    "keepalive_exhausted": dict(script=[tool("file_read", file_path="README.md")]
                                + [text("I think the fix is to change the greeting.")] * 30,
                                args=YOLO + BUGFIX, files=README, code=1),
    "no_edit_stall": dict(script=[tool("grep", pattern=f"needle{i}", path=".") for i in range(90)] + [text("x")] * 5,
                          args=YOLO + ["--max-turns", "200"] + BUGFIX, files=README, code=1),
    "escalation_terminate": dict(script=[tool("file_read", file_path="README.md")] * 40 + [text("x")] * 5,
                                 args=YOLO + ["--max-turns", "200"] + BUGFIX, files=README, code=1),
    # the policy stops because it is confident the task is done: a success
    "superinference_stop": dict(script=[tool("bash", command=f"echo step {i}") for i in range(40)] + [text("x")],
                                args=YOLO, env={"SUPERINFERENCE_ENFORCING": "1"}, code=0, stop_reason="confidence",
                                json_result={"exitReason": "completed", "ok": True, "stopReason": "confidence"}),
}


def run_case(name, c):
    with MockModel() as m:
        m.script = list(c["script"])
        m.model_info = c.get("model_info", {})
        r = run_detached(c.get("args", []), m, env=c.get("env"), files=c.get("files"),
                         timeout=180, signal_after=c.get("signal_after"))
    done = r.first("done") or {}
    got = done.get("exitReason")
    if got != name:
        return False, f"exitReason {got!r} (exit {r.exit_code}); stderr: {r.stderr[-300:]!r}"
    if r.exit_code != c["code"]:
        return False, f"exitReason ok but exit code {r.exit_code}, expected {c['code']}"
    if c.get("stop_reason") and done.get("stopReason") != c["stop_reason"]:
        return False, f"done.stopReason {done.get('stopReason')!r}, expected {c['stop_reason']!r}"
    if c.get("json_result"):
        # the same run as one --output-format json result
        with MockModel() as m:
            m.script = list(c["script"])
            r = run_detached(c.get("args", []), m, env=c.get("env"), files=c.get("files"), timeout=180,
                             output_format="json", signal_after=c.get("signal_after"))
        try:
            res = json.loads(r.stdout[r.stdout.index("{"):])
        except ValueError:
            return False, f"no json result (exit {r.exit_code})"
        wrong = {k: res.get(k) for k, v in c["json_result"].items() if res.get(k) != v}
        if wrong or r.exit_code != c["code"]:
            return False, f"json result {wrong} (exit {r.exit_code}), expected {c['json_result']}"
    return True, ""


def main():
    wanted = sys.argv[1:] or list(CASES)
    for name in wanted:
        if name not in CASES:
            emit("FAIL", f"exitReasons/{name}", "advertised but no case in tests/exit-reasons.py")
            continue
        try:
            ok, detail = run_case(name, CASES[name])
        except Exception as ex:  # a harness error is a failed check, not a crash of the suite
            ok, detail = False, f"{type(ex).__name__}: {ex}"
        emit("PASS" if ok else "FAIL", f"exitReasons/{name}", detail)


if __name__ == "__main__":
    main()
