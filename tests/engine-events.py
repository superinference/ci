#!/usr/bin/env python3
"""Every engine event the binary advertises (`--introspect` engineEvents) must actually be
emitted by the released binary. Each event gets a scenario: a scripted mock-model turn
(tests/lib/ami_harness.py) plus the files / env / flags that make the binary produce it,
observed on the `--output-format jsonl` event stream of a detached run.

Output: PASS|FAIL|SKIP engineEvents/<event>[\\t<detail>] per advertised event, so the
introspect-behavior handler can report each one. An advertised event with no scenario
here FAILS ("add a scenario").

Usage: engine-events.py [event ...]   (default: every advertised event)
"""
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from ami_harness import (AMI, MockModel, check, emit, http_error, reasoning, run_detached,  # noqa: E402
                         text, tool, tools)

YOLO = ["--yolo"]
LONG_TEXT = "\n".join(f"line {i}" for i in range(30))

# A tiny MCP stdio server: one tool, a resource; after `initialized` it announces a resource
# update and a tool-list change, then exits after a short while so the client sees it drop.
MCP_SERVER = r'''
import json, os, sys, threading, time
COUNT = [0]
if "--exit-after" in sys.argv:
    threading.Timer(float(sys.argv[sys.argv.index("--exit-after") + 1]), lambda: os._exit(0)).start()
def send(o): sys.stdout.write(json.dumps(o) + "\n"); sys.stdout.flush()
for line in sys.stdin:
    try: m = json.loads(line)
    except ValueError: continue
    mid, meth = m.get("id"), m.get("method")
    if meth == "initialize":
        send({"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": m["params"].get("protocolVersion", "2025-06-18"),
              "capabilities": {"tools": {"listChanged": True}, "resources": {"subscribe": True, "listChanged": True}, "logging": {}},
              "serverInfo": {"name": "cimock", "version": "1.0.0"}}})
    elif meth == "notifications/initialized":
        def later():
            time.sleep(1.5)
            send({"jsonrpc": "2.0", "method": "notifications/resources/updated", "params": {"uri": "mock://doc"}})
            send({"jsonrpc": "2.0", "method": "notifications/tools/list_changed"})
        threading.Thread(target=later, daemon=True).start()
    elif meth == "tools/list":
        send({"jsonrpc": "2.0", "id": mid, "result": {"tools": [{"name": "ping", "description": "ping", "inputSchema": {"type": "object", "properties": {}}}]}})
    elif meth == "tools/call":
        COUNT[0] += 1  # changing output, so a polled tool reports an update
        send({"jsonrpc": "2.0", "id": mid, "result": {"content": [{"type": "text", "text": f"pong {COUNT[0]}"}]}})
    elif meth == "resources/list":
        send({"jsonrpc": "2.0", "id": mid, "result": {"resources": [{"uri": "mock://doc", "name": "doc"}]}})
    elif meth == "resources/read":
        send({"jsonrpc": "2.0", "id": mid, "result": {"contents": [{"uri": "mock://doc", "text": "hello"}]}})
    elif meth == "resources/subscribe":
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
    elif mid is not None:
        send({"jsonrpc": "2.0", "id": mid, "result": {}})
'''


def mcp_files():
    return {"mcp_server.py": MCP_SERVER}


def mcp_args(cwd_marker="__CWD__", extra_args=(), **server):
    cfg = {"command": "python3", "args": ["-u", f"{cwd_marker}/mcp_server.py", *extra_args], **server}
    return ["--mcp-config", json.dumps({"mcpServers": {"cimock": cfg}})]


def hooks_settings(event_key="PreToolUse"):
    # async: only async hooks report their completion as a hook_response
    # project hooks in a fresh (untrusted) folder never run; the user file does
    return {"~/.ami/hooks.json": {event_key: [{"matcher": "*", "hooks": [{"type": "command", "command": "echo hooked", "async": True}]}]}}


def teammate_worker(req):
    """Background replies for a named teammate: load send_message, message the lead, stop."""
    msgs = req.get("messages") or []
    if "WORKERJOB" not in json.dumps(msgs):
        return text("ok")
    names = [t.get("function", {}).get("name") for t in req.get("tools") or []]
    if "send_message" not in names:
        return tool("tool_search", query="select:send_message")
    if "status update from worker" in json.dumps([m for m in msgs if m.get("role") == "tool"]):
        return text("worker done")
    return tool("send_message", to="main", content="status update from worker")


# event -> dict(script=[...], args=[...], env={...}, files={...}, check=callable(result)->(ok, detail))
SCENARIOS = {
    # plain turn
    "session_start": dict(script=[text("hi")]),
    "session_init": dict(script=[text("hi")]),
    "system_prompt": dict(script=[text("hi")]),
    "user_message": dict(script=[text("hi")]),
    "text_delta": dict(script=[text("hi")]),
    "turn_complete": dict(script=[text("hi")]),
    "usage_update": dict(script=[text("hi", usage={"prompt_tokens": 10, "completion_tokens": 2, "total_tokens": 12})]),
    "analytics_summary": dict(script=[text("hi")]),
    "done": dict(script=[text("hi")]),
    "superinference_state": dict(script=[tool("bash", command="echo hi"), text("fin")], args=YOLO),
    # tools
    "tool_call_generating": dict(script=[tool("bash", command="echo hi"), text("fin")], args=YOLO),
    "permission_checking": dict(script=[tool("bash", command="echo hi"), text("fin")], args=YOLO),
    "tool_use_start": dict(script=[tool("bash", command="echo hi"), text("fin")], args=YOLO),
    "tool_use_progress": dict(script=[tool("bash", command="echo hi"), text("fin")], args=YOLO),
    "tool_use_result": dict(script=[tool("bash", command="echo hi"), text("fin")], args=YOLO),
    "checkpoint_created": dict(script=[tool("file_read", file_path="__CWD__/a.txt"),
                                       tool("file_edit", file_path="__CWD__/a.txt", old_string="one", new_string="two"), text("fin")],
                               args=YOLO, files={"a.txt": "one\n"},
                               # detached runs only checkpoint on explicit opt-in
                               env={"SUPERINFERENCE_ENABLE_SDK_FILE_CHECKPOINTING": "1"}),
    # The checklist is task_tracker: a change to it emits todo_update.
    "todo_update": dict(script=[tool("task_tracker", action="create", subject="do it", activeForm="doing it"), text("fin")], args=YOLO),
    "task_updated": dict(script=[tool("task_tracker", action="create", subject="ci task", description="from ci"), text("fin")], args=YOLO),
    "skill_activated": dict(script=[tool("skill", skill="__SKILL__"), text("fin")], args=YOLO),
    "background_task_complete": dict(script=[tool("bash", command="echo bg", run_in_background=True),
                                             tool("bash", command="sleep 2"), text("fin")], args=YOLO),
    "subagent_start": dict(script=[tool("task", description="ci sub", prompt="say hi __MARKER__"), text("sub done"), text("fin")], args=YOLO),
    "subagent_progress": dict(script=[tool("task", description="ci sub", prompt="run a command __MARKER__"),
                                      tool("bash", command="echo from-sub"), text("sub done"), text("fin")], args=YOLO),
    "subagent_result": dict(script=[tool("task", description="ci sub", prompt="say hi __MARKER__"), text("sub done"), text("fin")], args=YOLO),
    # the deepseek provider parses `reasoning_content` deltas into thinking
    "thinking_delta": dict(script=[reasoning("pondering the request", "answer")], env={"AI_PROVIDER": "deepseek"}),
    "suggest_file_save": dict(script=[text(LONG_TEXT)]),
    # failures and limits
    "error": dict(script=[http_error(400, "bad request from mock")] * 3),
    "error_classified": dict(script=[http_error(400, "bad request from mock")] * 3),
    "retry_attempt": dict(script=[http_error(503, "overloaded")] + [text("recovered")]),
    "max_turns_reached": dict(script=[tool("bash", command="echo 1"), tool("bash", command="echo 2"), tool("bash", command="echo 3")],
                              args=YOLO + ["--max-turns", "2"]),
    # project content
    "external_import_blocked": dict(script=[text("hi")], files={"CLAUDE.md": "Project rules.\n@/etc/hostname\n"}),
    "hook_response": dict(script=[tool("bash", command="sleep 1"), text("fin")], args=YOLO, files=hooks_settings()),
    "session_title": dict(script=[text("hi")], env={"AMI_ENABLE_TITLE_GENERATION": "1"}),
    # project config `memoryCriticalRssBytes` far below any real RSS → the engine warns
    "memory_warning": dict(script=[tool("bash", command="echo hi"), text("fin")], args=YOLO,
                           files={".ami/config.json": {"memoryCriticalRssBytes": 1024}}),
    # project `autoMode` rules install the safety classifier; a command that changes
    # something (read-only ones skip it) is checked first. The classifier answers "allow".
    "classifier_checking": dict(script=[tool("bash", command="touch made.txt"), text("fin")], args=YOLO, background=text("allow"),
                                files={".ami/config.json": {"autoMode": {"allow": ["creating files in the project"], "soft_deny": ["deleting files"]}}}),
    # a background sub-agent whose model calls fail ends without completing; the parent
    # learns of it after its next tool round
    "agent_turn_stop": dict(script=[tool("task", description="doomed", prompt="do the thing", run_in_background=True),
                                    tool("bash", command="sleep 3"), tool("bash", command="sleep 1"), text("fin")],
                            args=YOLO, background=http_error(400, "subagent model rejected the request")),
    # no API key → the FRITO pool picks a provider (here one pointed at the mock) and
    # announces the selection
    "provider_changed": dict(script=[text("hi from the pool")], env={"AI_API_KEY": "", "AI_PROVIDER": ""},
                             files={"~/.ami/frito.json": {"enabled": True, "quality": "balanced", "referenceProvider": "cimock", "referenceModel": "m",
                                    "providers": {"cimock": {"keys": ["k-ci"], "model": "m", "tier": "permanent",
                                                             "baseUrl": "http://127.0.0.1:__PORT__/v1", "apiCompat": "openai"}}}}),
    # a named background teammate messages the lead; the lead relays it after a tool round
    "peer_message": dict(script=[tool("team_create", team_name="ci"),
                                 tool("task", description="worker", name="worker", team_name="ci",
                                      prompt="WORKERJOB report status", run_in_background=True),
                                 tool("bash", command="sleep 4"), tool("bash", command="sleep 1"), text("fin")],
                         args=YOLO, background=teammate_worker),
    # MCP
    # the server exits mid-run → the client reports the connection change
    "mcp_connection_changed": dict(script=[tool("bash", command="sleep 4"), tool("bash", command="sleep 1"), text("fin")], args=YOLO + mcp_args(extra_args=["--exit-after", "2"]), files=mcp_files()),
    "mcp_resource_update": dict(script=[tool("bash", command="sleep 3"), text("fin")], args=YOLO + mcp_args(), files=mcp_files()),
    "mcp_polling_update": dict(script=[tool("bash", command="sleep 4"), text("fin")],
                               args=YOLO + mcp_args(pollTools=[{"tool": "ping", "intervalMs": 500}]), files=mcp_files()),
}


def first_core_skill():
    return "debug"


def _unused_first_core_skill():
    try:
        out = subprocess.run(AMI + ["--introspect"], capture_output=True, text=True, timeout=60,
                             env={**os.environ, "HOME": "/nonexistent-ci-home"}).stdout
        skills = json.loads(out).get("skills") or []
        for s in skills:
            name = s.get("name") if isinstance(s, dict) else s
            if name:
                return name
    except Exception:
        pass
    return "debugging"


def substitute(obj, mapping):
    if isinstance(obj, str):
        for k, v in mapping.items():
            obj = obj.replace(k, v)
        return obj
    if isinstance(obj, list):
        return [substitute(x, mapping) for x in obj]
    if isinstance(obj, tuple):
        return tuple(substitute(x, mapping) for x in obj)
    if isinstance(obj, dict):
        return {k: substitute(v, mapping) for k, v in obj.items()}
    return obj


# Events that need a person at the keyboard; tests/interactive-events.py covers them.
INTERACTIVE_EVENTS = {"user_question", "plan_mode_changed", "skill_improvement"}


def run_scenario(event, sc, skill):
    with MockModel() as mock:
        import tempfile
        # files may reference the project dir; run_detached makes the dir, so pre-create here
        proj = tempfile.mkdtemp(prefix="ami-ev-proj-")
        mapping = {"__CWD__": proj, "__MARKER__": mock.marker, "__SKILL__": skill, "__PORT__": str(mock.port)}
        mock.script = substitute(list(sc.get("script", [])), mapping)
        if "background" in sc:
            mock.background = sc["background"]
        args = substitute(list(sc.get("args", [])), mapping)
        files = {k: substitute(v, mapping) for k, v in (sc.get("files") or {}).items()}
        # the harness writes them: relative → project, "~/" → the run's HOME
        r = run_detached(args, mock, env=sc.get("env"), files=files, cwd=proj, timeout=sc.get("timeout", 120))
        return r


def main():
    live = json.loads(subprocess.run(AMI + ["--introspect"], capture_output=True, text=True, timeout=60).stdout or "{}")
    advertised = [e if isinstance(e, str) else (e.get("name") or e.get("type")) for e in live.get("engineEvents") or []]
    wanted = sys.argv[1:] or advertised
    skill = first_core_skill()
    for ev in wanted:
        if ev in INTERACTIVE_EVENTS:
            continue  # reported by interactive-events.py, which drives the TUI
        sc = SCENARIOS.get(ev)
        if sc is None:
            emit("FAIL", f"engineEvents/{ev}", "advertised but no scenario in tests/engine-events.py")
            continue
        r = run_scenario(ev, sc, skill)
        got = r.first(ev)
        check(got is not None, f"engineEvents/{ev}",
              f"not emitted (exit {r.exit_code}; saw {sorted(set(t for t in r.types if t))}; stderr: {r.stderr.strip()[-200:]})")


if __name__ == "__main__":
    main()
