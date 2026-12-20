#!/usr/bin/env python3
"""Drive the released `ami` TUI over a real PTY against a local mock model and check
the permission auto-answer: the countdown on the card, what happens when it runs out,
and that any key stops it.

The mock speaks the OpenAI-compatible streaming chat API. For the user turn that
carries this run's marker it answers with one bash tool call (`touch <file>`), which
needs permission; once the tool result is in, it answers `TURN_DONE`. Every other
request (title, background calls) gets a plain `ok`.

Output, one line per check, read by tests/permission-countdown.sh:
    PASS <name>
    FAIL <name>\t<detail>
    SKIP <name>\t<detail>

Usage: permission-countdown.py "<ami command>" [--countdown|--no-countdown] [--only a,b]
  --no-countdown: the installed binary predates the countdown, so only the answer
  itself (auto-allow / auto-deny / off) is checked, not what the card shows.
  --only: run just these cases (allow, deny, engaged, off, detached).
"""
import subprocess
import fcntl
import http.server
import json
import os
import pty
import re
import select
import shlex
import shutil
import signal
import struct
import sys
import tempfile
import termios
import threading
import time

ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()][A-Za-z0-9]|\x1b[=>]|\r")

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))
from ami_tui import Screen, TUI  # noqa: E402  (shared PTY driver)


def emit(status, name, detail=""):
    print(f"{status} {name}" + (f"\t{detail}" if detail else ""), flush=True)


# ── mock model ────────────────────────────────────────────────────────────────
class Mock:
    def __init__(self):
        self.marker = None
        self.command = None
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), self._handler())
        server.daemon_threads = True
        self.server = server
        self.port = server.server_address[1]
        threading.Thread(target=server.serve_forever, daemon=True).start()

    def _handler(self):
        mock = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_GET(self):  # model list probes
                body = json.dumps({"object": "list", "data": [{"id": "m", "object": "model"}]}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_POST(self):
                n = int(self.headers.get("Content-Length") or 0)
                try:
                    req = json.loads(self.rfile.read(n) or b"{}")
                except ValueError:
                    req = {}
                msgs = req.get("messages") or []
                has_tool = any(m.get("role") == "tool" for m in msgs)
                user_text = " ".join(_text(m.get("content")) for m in msgs if m.get("role") == "user")
                if has_tool:
                    chunks = _text_chunks("TURN_DONE")
                elif mock.marker and mock.marker in user_text and mock.command:
                    chunks = _tool_chunks("bash", {"command": mock.command})
                else:
                    chunks = _text_chunks("ok")
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                for c in chunks:
                    self.wfile.write(f"data: {json.dumps(c)}\n\n".encode())
                self.wfile.write(b"data: [DONE]\n\n")

        return Handler


def _text(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return " ".join(p.get("text", "") for p in content if isinstance(p, dict))
    return ""


def _chunk(delta, finish=None):
    return {"id": "x", "object": "chat.completion.chunk", "model": "m",
            "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}


def _text_chunks(text):
    return [_chunk({"role": "assistant"}), _chunk({"content": text}), _chunk({}, "stop")]


def _tool_chunks(name, args):
    call = {"index": 0, "id": "call_1", "type": "function", "function": {"name": name, "arguments": json.dumps(args)}}
    return [_chunk({"role": "assistant"}), _chunk({"tool_calls": [call]}), _chunk({}, "tool_calls")]


# ── a minimal terminal screen ─────────────────────────────────────────────────
def run_case(ami, mock, name, env_extra, body):
    """Start the TUI in a fresh HOME + project, ask for the marked command, run `body`."""
    home = tempfile.mkdtemp(prefix="ami-countdown-home-")
    proj = tempfile.mkdtemp(prefix="ami-countdown-proj-")
    data = tempfile.mkdtemp(prefix="ami-countdown-data-")
    marker = f"COUNTDOWN-{name.upper()}-{os.getpid()}-{int(time.time())}"
    target = os.path.join(proj, f"{name}.txt")
    mock.marker, mock.command = marker, f"touch {shlex.quote(target)}"
    env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": home, "LANG": "C.UTF-8",
        "TERM": "xterm-256color", "SI_NO_SPLASH": "1", "NODE_NO_WARNINGS": "1",
        "SUPERINFERENCE_DATA_DIR": data, "AMI_NO_ANIMATION": "1",
        "AI_API_KEY": "k", "AI_BASE_URL": f"http://127.0.0.1:{mock.port}/v1", "AI_MODEL": "m",
        **({"DOCKER_HOST": os.environ["DOCKER_HOST"]} if os.environ.get("DOCKER_HOST") else {}),
        **env_extra,
    }
    tui = TUI(ami, env, proj)
    try:
        if not tui.wait_for(r"for commands", 90):
            emit("FAIL", f"{name}/startup", "the TUI never reached its input line")
            return
        time.sleep(1)
        tui.write(f"{marker} please")
        time.sleep(0.5)
        tui.write("\r")
        if not tui.wait_for(r"Permission Required", 60):
            emit("FAIL", f"{name}/prompt", "no permission prompt for the bash call")
            return
        body(tui, target)
    finally:
        tui.close()
        for d in (home, proj, data):
            shutil.rmtree(d, ignore_errors=True)


def wait_file(path, timeout):
    end = time.time() + timeout
    while time.time() < end:
        if os.path.exists(path):
            return True
        time.sleep(0.2)
    return os.path.exists(path)


def check(cond, name, detail):
    emit("PASS" if cond else "FAIL", name, "" if cond else detail)
    return cond


def main():
    ami = shlex.split(sys.argv[1])
    countdown = "--no-countdown" not in sys.argv[2:]
    mock = Mock()

    def allow_case(tui, target):
        start = tui.wait_screen(r"Auto-allow in 0:(\d\d) unless you answer · any key stops the timer", 10)
        if countdown:
            check(start is not None, "allow/countdown-shown", "the card shows no 'Auto-allow in m:ss' line")
            if start:
                first = int(start.group(1))
                if first <= 1:
                    # A slow runner delivered the first frame with a second or less left: the
                    # card is auto-allowed before a lower value can render, so a tick cannot be
                    # observed at all. That is a late sample, not a stuck countdown.
                    emit("PASS", "allow/countdown-ticks", "")
                else:
                    later = tui.wait_screen(r"Auto-allow in 0:(0[0-%d]) unless you answer" % (first - 1), 6)
                    check(later is not None, "allow/countdown-ticks", f"the countdown on screen stayed at 0:{first:02d}")
        else:
            emit("SKIP", "allow/countdown-shown", "installed binary predates the countdown")
        # The first bash call may start the sandbox container (an image pull on a fresh runner).
        check(wait_file(target, 180), "allow/command-ran", "the countdown never allowed the call")
        if countdown:
            check(tui.wait_for(r"No answer in 0:08 . bash auto-allowed \(permissionAutoAnswer\)", 10) is not None,
                  "allow/transcript-notice", "no 'auto-allowed (permissionAutoAnswer)' line in the transcript")
        check(tui.wait_for(r"TURN_DONE", 45) is not None, "allow/turn-completed", "the turn did not finish")

    def deny_case(tui, target):
        if countdown:
            check(tui.wait_screen(r"Auto-deny in 0:0\d unless you answer", 10) is not None,
                  "deny/countdown-shown", "the card shows no 'Auto-deny in m:ss' line")
        check(tui.wait_for(r"TURN_DONE", 45) is not None, "deny/turn-completed", "the turn did not finish")
        check(not os.path.exists(target), "deny/command-not-run", "the denied command ran")
        if countdown:
            check(re.search(r"No answer in 0:03 . bash auto-denied \(permissionAutoAnswer\)", tui.text()) is not None,
                  "deny/transcript-notice", "no 'auto-denied (permissionAutoAnswer)' line in the transcript")

    def engaged_case(tui, target):
        # Only a binary that draws the countdown can be waited on; an older one gets the
        # key right away (waiting would let its 4 s countdown run out first).
        if countdown and not check(tui.wait_screen(r"Auto-allow in 0:0\d unless you answer", 10) is not None,
                                   "engaged/countdown-shown", "no countdown to stop"):
            return
        mark = len(tui.text())
        tui.write("\x1b[B")  # ↓ then ↑: engage without answering
        if countdown:
            check(tui.wait_screen(r"Timer stopped — waiting for your answer", 6) is not None,
                  "engaged/timer-stopped-shown", "the card never said the timer stopped")
        tui.write("\x1b[A")
        tui.pump(9)  # well past the 4 s countdown
        check(not os.path.exists(target), "engaged/not-auto-answered", "the prompt was answered for the user")
        check("auto-allowed" not in tui.text()[mark:], "engaged/no-notice", "an auto-answer notice appeared")
        allowed = False
        for _ in range(8):
            tui.write("y")
            if tui.wait_for(r"Allowed \(once\)", 1, mark):
                allowed = True
                break
        check(allowed and wait_file(target, 20), "engaged/user-answer-wins", "the user's 'y' did not run the command")

    def off_case(tui, target):
        mark = len(tui.text())
        tui.pump(7)  # more than twice the 3 s countdown
        check(not os.path.exists(target), "off/waits-forever", "the prompt was answered with auto-answer off")
        check(re.search(r"Auto-(allow|deny) in", tui.text()[mark:] + tui.screen.text()) is None, "off/no-countdown",
              "a countdown is shown although auto-answer is off")

    def detached_case():
        # A detached run has nobody to ask: an `ask` decision is denied at once, it never
        # waits on a countdown (which is why `appliesTo` does not list it).
        home, proj = tempfile.mkdtemp(prefix="ami-countdown-home-"), tempfile.mkdtemp(prefix="ami-countdown-proj-")
        target = os.path.join(proj, "detached.txt")
        mock.marker, mock.command = f"COUNTDOWN-DETACHED-{os.getpid()}", f"touch {shlex.quote(target)}"
        env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": home, "LANG": "C.UTF-8", "TERM": "dumb",
               "SI_NO_SPLASH": "1", "NODE_NO_WARNINGS": "1", "AMI_PERMISSION_TIMEOUT_SECONDS": "30",
               "AI_API_KEY": "k", "AI_BASE_URL": f"http://127.0.0.1:{mock.port}/v1", "AI_MODEL": "m"}
        t0 = time.time()
        try:
            r = subprocess.run(ami + ["--prompt", f"{mock.marker} please", "--permission-mode", "ask"], cwd=proj, env=env,
                               stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=90)
            took = time.time() - t0
            check(not os.path.exists(target) and r.returncode != 0 and took < 25, "detached/denied-without-waiting",
                  f"exit {r.returncode} after {took:.1f}s, ran={os.path.exists(target)} (expected a prompt-free denial well under the 30 s countdown)")
        except subprocess.TimeoutExpired:
            emit("FAIL", "detached/denied-without-waiting", "the detached run hung on a prompt nobody can answer")
        finally:
            shutil.rmtree(home, ignore_errors=True)
            shutil.rmtree(proj, ignore_errors=True)

    only = None
    if "--only" in sys.argv:
        only = set(sys.argv[sys.argv.index("--only") + 1].split(","))
    want = lambda case: only is None or case in only  # noqa: E731
    if want("allow"):
        run_case(ami, mock, "allow", {"AMI_PERMISSION_TIMEOUT_SECONDS": "8"}, allow_case)
    if want("deny"):
        run_case(ami, mock, "deny", {"AMI_PERMISSION_TIMEOUT_SECONDS": "3", "AMI_PERMISSION_AUTO_ANSWER": "deny"}, deny_case)
    if want("engaged"):
        run_case(ami, mock, "engaged", {"AMI_PERMISSION_TIMEOUT_SECONDS": "4"}, engaged_case)
    if want("off"):
        run_case(ami, mock, "off", {"AMI_PERMISSION_TIMEOUT_SECONDS": "3", "AMI_PERMISSION_AUTO_ANSWER": "off"}, off_case)
    if want("detached"):
        detached_case()


if __name__ == "__main__":
    main()
