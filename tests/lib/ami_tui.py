"""Drive the interactive TUI of the binary over a real PTY.

`Screen` applies the output stream to a grid, because the renderer repaints only what
changed (cursor moves + line tails), so what the user sees is only known that way.
`TUI` owns the PTY; `start_tui` starts it in a fresh HOME + project against a
`MockModel` from ami_harness.
"""
import fcntl
import os
import pty
import re
import select
import shutil
import signal
import struct
import tempfile
import termios
import time

ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()][A-Za-z0-9]|\x1b[=>]|\r")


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



class Session:
    """A started TUI plus its scratch dirs; use as a context manager."""

    def __init__(self, tui, home, proj, data):
        self.tui, self.home, self.proj, self.data = tui, home, proj, data

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.tui.close()
        for d in (self.home, self.proj, self.data):
            shutil.rmtree(d, ignore_errors=True)


def start_tui(ami, mock, args=(), env=None, files=None, ready=r"for commands", ready_timeout=90):
    """Start `ami <args>` interactively in a fresh HOME + project wired to `mock`.
    `files` = {relpath: content} ("~/" prefix -> HOME). Returns a Session, or None
    when the input line never appears."""
    import json
    home = tempfile.mkdtemp(prefix="ami-tui-home-")
    proj = tempfile.mkdtemp(prefix="ami-tui-proj-")
    data = tempfile.mkdtemp(prefix="ami-tui-data-")
    for rel, content in (files or {}).items():
        path = os.path.join(home, rel[2:]) if rel.startswith("~/") else os.path.join(proj, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(content if isinstance(content, str) else json.dumps(content))
    full_env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": home, "LANG": "C.UTF-8",
        "TERM": "xterm-256color", "SI_NO_SPLASH": "1", "NODE_NO_WARNINGS": "1",
        "SUPERINFERENCE_DATA_DIR": data, "AMI_NO_ANIMATION": "1", "AMI_SANDBOX": "off",
        "AI_API_KEY": "k", "AI_BASE_URL": f"http://127.0.0.1:{mock.port}/v1", "AI_MODEL": "m",
        **({"DOCKER_HOST": os.environ["DOCKER_HOST"]} if os.environ.get("DOCKER_HOST") else {}),
        **(env or {}),
    }
    tui = TUI(list(ami) + list(args), full_env, proj)
    session = Session(tui, home, proj, data)
    if not tui.wait_for(ready, ready_timeout):
        session.__exit__(None, None, None)
        return None
    time.sleep(1)
    return session


def submit(tui, text):
    """Type a prompt and send it (typed first, Enter after, as a person would)."""
    tui.write(text)
    time.sleep(0.5)
    tui.write("\r")
