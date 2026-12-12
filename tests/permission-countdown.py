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
# The TUI repaints only what changed (e.g. `ESC[18G` + "7 unless you answer…" when the
# countdown ticks), so what the user sees is only known by applying the stream to a
# screen. This handles what the renderer emits: cursor moves, erases, CR/LF, scrolling.
class Screen:
    CSI = re.compile(r"\x1b\[([?<>=]?)([0-9;]*)[ -/]*([@-~])")
    OSC = re.compile(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)")

    def __init__(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.grid = [[" "] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.pending = ""

    def _lf(self):
        if self.r == self.rows - 1:
            self.grid.pop(0)
            self.grid.append([" "] * self.cols)
        else:
            self.r += 1

    def _csi(self, private, params, final):
        if private:
            return
        nums = [int(x) if x else 0 for x in params.split(";")] if params else []
        n = (nums[0] if nums else 0) or 1
        if final == "A":
            self.r = max(0, self.r - n)
        elif final == "B":
            self.r = min(self.rows - 1, self.r + n)
        elif final == "C":
            self.c = min(self.cols - 1, self.c + n)
        elif final == "D":
            self.c = max(0, self.c - n)
        elif final == "E":
            self.r = min(self.rows - 1, self.r + n); self.c = 0
        elif final == "F":
            self.r = max(0, self.r - n); self.c = 0
        elif final == "G":
            self.c = min(self.cols - 1, n - 1)
        elif final in "Hf":
            row = (nums[0] if nums else 1) or 1
            col = (nums[1] if len(nums) > 1 else 1) or 1
            self.r, self.c = min(self.rows, row) - 1, min(self.cols, col) - 1
        elif final == "K":
            mode = nums[0] if nums else 0
            line = self.grid[self.r]
            rng = range(self.c, self.cols) if mode == 0 else range(0, self.c + 1) if mode == 1 else range(self.cols)
            for i in rng:
                line[i] = " "
        elif final == "J":
            mode = nums[0] if nums else 0
            if mode == 0:
                self._csi("", "0", "K")
                for row in range(self.r + 1, self.rows):
                    self.grid[row] = [" "] * self.cols
            elif mode in (2, 3):
                self.grid = [[" "] * self.cols for _ in range(self.rows)]

    def feed(self, data):
        data = self.pending + data
        self.pending = ""
        i = 0
        while i < len(data):
            ch = data[i]
            if ch == "\x1b":
                m = self.CSI.match(data, i) or self.OSC.match(data, i)
                if m:
                    if m.re is self.CSI:
                        self._csi(m.group(1), m.group(2), m.group(3))
                    i = m.end()
                    continue
                if i + 1 >= len(data) or (data[i + 1] in "[]" and not re.search(r"[@-~\x07]", data[i + 2:])):
                    self.pending = data[i:]  # an escape split across reads
                    return
                i += 3 if data[i + 1] in "()" else 2
                continue
            if ch == "\r":
                self.c = 0
            elif ch == "\n":
                self._lf()
            elif ch == "\b":
                self.c = max(0, self.c - 1)
            elif ch >= " ":
                if self.c >= self.cols:
                    self.c = 0
                    self._lf()
                self.grid[self.r][self.c] = ch
                self.c += 1
            i += 1

    def text(self):
        return "\n".join("".join(row).rstrip() for row in self.grid)


# ── TUI over a PTY ────────────────────────────────────────────────────────────
class TUI:
    def __init__(self, argv, env, cwd):
        pid, fd = pty.fork()
        if pid == 0:
            os.chdir(cwd)
            try:
                os.execvpe(argv[0], argv, env)
            finally:
                os._exit(127)
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
        self.pid, self.fd, self.raw = pid, fd, ""
        self.screen = Screen(40, 120)

    def pump(self, seconds=0.1):
        end = time.time() + seconds
        while True:
            left = end - time.time()
            if left <= 0:
                return
            r, _, _ = select.select([self.fd], [], [], left)
            if not r:
                return
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                return
            if not data:
                return
            chunk = data.decode("utf-8", "replace")
            self.raw += chunk
            self.screen.feed(chunk)

    def text(self):
        return ANSI.sub("", self.raw)

    def wait_for(self, pattern, timeout, since=0):
        rx = re.compile(pattern)
        end = time.time() + timeout
        while time.time() < end:
            self.pump(0.2)
            m = rx.search(self.text(), since)
            if m:
                return m
        return None

    def wait_screen(self, pattern, timeout):
        """Wait until what is on screen right now matches (not the stream's history)."""
        rx = re.compile(pattern)
        end = time.time() + timeout
        while time.time() < end:
            self.pump(0.2)
            m = rx.search(self.screen.text())
            if m:
                return m
        return None

    def write(self, s):
        os.write(self.fd, s.encode())

    def close(self):
        try:
            self.write("\x03")
            self.pump(0.3)
            self.write("/quit\r")
            self.pump(2)
        except OSError:
            pass
        for sig in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.kill(self.pid, sig)
            except ProcessLookupError:
                break
            time.sleep(0.5)
        try:
            os.waitpid(self.pid, os.WNOHANG)
        except ChildProcessError:
            pass
        try:
            os.close(self.fd)
        except OSError:
            pass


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
                later = tui.wait_screen(r"Auto-allow in 0:(0[0-%d]) unless you answer" % max(0, first - 1), 6) if first > 0 else None
                check(later is not None, "allow/countdown-ticks", f"the countdown on screen stayed at 0:{first:02d}")
        else:
            emit("SKIP", "allow/countdown-shown", "installed binary predates the countdown")
        check(wait_file(target, 30), "allow/command-ran", "the countdown never allowed the call")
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
