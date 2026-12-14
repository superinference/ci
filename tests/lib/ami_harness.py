"""Drive the released `ami` binary against a local, scripted mock model.

The ci repo tests ami only through its interface: the binary. Most behaviour (engine
events, exit reasons, hooks, error handling, permission decisions) only shows during a
model turn, so this module gives every suite a keyless, deterministic model:

    with MockModel() as mock:
        mock.script = [tool("bash", command="echo hi"), text("done")]
        r = run_detached(["--prompt", "go", "--yolo"], mock)
        r.events            # parsed --output-format jsonl events
        r.types             # their `type` values, in order
        r.exit_code, r.stderr, r.cwd, r.home

The mock speaks the OpenAI-compatible chat API: streamed, or one JSON completion when the
request does not ask for a stream. `script` is consumed one entry
per request of the main conversation (a request whose messages contain `mock.marker`,
which run_detached puts in the prompt); background requests (titles, classifiers, ...)
get `mock.background` (default: plain text "ok"). An exhausted script answers "DONE".

Script entries (helpers below): text(), tool(), tools(), reasoning(), http_error(),
hang(), raw(). An entry may also be a callable(request_json) -> entry.
"""
import json
import os
import shlex
import shutil
import subprocess
import tempfile
import threading
import time
import http.server

AMI = shlex.split(os.environ.get("AMI", "ami"))


# ── script entries ────────────────────────────────────────────────────────────
def text(content, usage=None):
    return {"kind": "text", "content": content, "usage": usage}


def tool(tool_name, /, _usage=None, **args):
    """One tool call; `tool_name` is positional-only so a tool argument may be called `name`.
    `_usage` (OpenAI usage dict) is reported with the call, e.g. to drive a cost limit."""
    return {"kind": "tools", "calls": [(tool_name, args)], "usage": _usage}


def tools(*calls):
    """tools(("bash", {"command": "ls"}), ("file_read", {"path": "x"}))"""
    return {"kind": "tools", "calls": list(calls)}


def reasoning(thought, content="ok"):
    return {"kind": "reasoning", "thought": thought, "content": content}


def http_error(status, message="mock error", headers=None, err_type=None):
    return {"kind": "error", "status": status, "message": message, "headers": headers or {}, "type": err_type}


def hang(seconds):
    return {"kind": "hang", "seconds": seconds}


def raw(status, body, content_type="application/json", headers=None):
    return {"kind": "raw", "status": status, "body": body, "content_type": content_type, "headers": headers or {}}


def _chunk(delta, finish=None, usage=None):
    c = {"id": "mock", "object": "chat.completion.chunk", "model": "m",
         "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
    if usage:
        c["usage"] = usage
    return c


def _text_of(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return " ".join(p.get("text", "") for p in content if isinstance(p, dict))
    return ""


class MockModel:
    def __init__(self):
        self.marker = f"MOCKTURN{os.getpid()}x{int(time.time() * 1000) % 10**8}"
        self.script = []
        self.background = text("ok")
        self.model_info = {}  # extra fields for the GET /models record, e.g. context_length
        self.requests = []          # every request body (parsed), in arrival order
        self.main_requests = []     # the ones that consumed a script entry
        self._lock = threading.Lock()
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), self._handler())
        self.server.daemon_threads = True
        self.port = self.server.server_address[1]
        self.base_url = f"http://127.0.0.1:{self.port}/v1"
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.server.shutdown()

    def _next(self, req):
        msgs = req.get("messages") or []
        main = any(self.marker in _text_of(m.get("content")) for m in msgs if m.get("role") == "user")
        with self._lock:
            self.requests.append(req)
            if not main:
                entry = self.background
            else:
                self.main_requests.append(req)
                entry = self.script.pop(0) if self.script else text("DONE")
        return entry(req) if callable(entry) else entry

    def _handler(self):
        mock = self

        class H(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):
                pass

            def _send(self, status, body, ctype, headers=None):
                data = body.encode() if isinstance(body, str) else body
                self.send_response(status)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(data)))
                for k, v in (headers or {}).items():
                    self.send_header(k, str(v))
                self.end_headers()
                self.wfile.write(data)

            def do_GET(self):
                record = {"id": "m", "object": "model", **(mock.model_info or {})}
                self._send(200, json.dumps({"object": "list", "data": [record]}), "application/json")

            def do_POST(self):
                n = int(self.headers.get("Content-Length") or 0)
                try:
                    req = json.loads(self.rfile.read(n) or b"{}")
                except ValueError:
                    req = {}
                e = mock._next(req)
                k = e["kind"]
                if k == "hang":
                    time.sleep(e["seconds"])
                    e = text("late")
                    k = "text"
                if k == "error":
                    body = {"error": {"message": e["message"], "type": e["type"] or "mock_error", "code": e["status"]}}
                    self._send(e["status"], json.dumps(body), "application/json", e["headers"])
                    return
                if k == "raw":
                    self._send(e["status"], e["body"], e["content_type"], e["headers"])
                    return
                if not req.get("stream"):
                    # one-shot completion (e.g. the safety classifier's generateText call)
                    msg = {"role": "assistant", "content": None}
                    if k in ("text", "reasoning"):
                        msg["content"] = e["content"]
                    elif k == "tools":
                        msg["tool_calls"] = [{"id": f"call_{i}_{len(mock.requests)}", "type": "function",
                                              "function": {"name": name, "arguments": json.dumps(args)}}
                                             for i, (name, args) in enumerate(e["calls"])]
                    body = {"id": "mock", "object": "chat.completion", "created": 0, "model": req.get("model", "m"),
                            "choices": [{"index": 0, "message": msg, "finish_reason": "tool_calls" if k == "tools" else "stop"}],
                            "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}}
                    self._send(200, json.dumps(body), "application/json")
                    return
                chunks = [_chunk({"role": "assistant"})]
                if k == "text":
                    chunks += [_chunk({"content": e["content"]}), _chunk({}, "stop", e.get("usage"))]
                elif k == "reasoning":
                    chunks += [_chunk({"reasoning_content": e["thought"]}), _chunk({"content": e["content"]}), _chunk({}, "stop")]
                elif k == "tools":
                    for i, (name, args) in enumerate(e["calls"]):
                        chunks.append(_chunk({"tool_calls": [{"index": i, "id": f"call_{i}_{len(mock.requests)}", "type": "function",
                                                              "function": {"name": name, "arguments": json.dumps(args)}}]}))
                    chunks.append(_chunk({}, "tool_calls", e.get("usage")))
                payload = "".join(f"data: {json.dumps(c)}\n\n" for c in chunks) + "data: [DONE]\n\n"
                self._send(200, payload, "text/event-stream")

        return H


# ── running the binary ────────────────────────────────────────────────────────
class Result:
    def __init__(self, proc, cwd, home, took):
        self.exit_code = proc.returncode
        self.stdout = proc.stdout
        self.stderr = proc.stderr
        self.cwd, self.home, self.took = cwd, home, took
        self.events = []
        for line in proc.stdout.splitlines():
            line = line.strip()
            if line.startswith("{"):
                try:
                    self.events.append(json.loads(line))
                except ValueError:
                    pass
        self.types = [e.get("type") for e in self.events]

    def first(self, etype):
        return next((e for e in self.events if e.get("type") == etype), None)

    def all(self, etype):
        return [e for e in self.events if e.get("type") == etype]

    @property
    def report(self):
        """The run report: the `done` event's report, or the last JSON object printed."""
        for e in reversed(self.events):
            if isinstance(e.get("report"), dict):
                return e["report"]
            if "stoppedAt" in e:
                return e
        return {}


def base_env(mock, home, extra=None):
    env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": home, "LANG": "C.UTF-8", "TERM": "dumb",
        "SI_NO_SPLASH": "1", "NODE_NO_WARNINGS": "1", "AMI_SANDBOX": "off", "AMI_NO_ANIMATION": "1",
        "SUPERINFERENCE_DATA_DIR": os.path.join(home, ".ami-data"),
        "AI_API_KEY": "k", "AI_BASE_URL": mock.base_url if mock else "http://127.0.0.1:1/v1", "AI_MODEL": "m",
    }
    if os.environ.get("DOCKER_HOST"):
        env["DOCKER_HOST"] = os.environ["DOCKER_HOST"]
    env.update(extra or {})
    return env


def run_detached(args, mock=None, env=None, files=None, prompt=None, timeout=120, output_format="jsonl", keep=False, stdin=None, cwd=None,
                 signal_after=None):
    """Run `ami <args>` in a fresh HOME + project. `files` = {relpath: content} written into the
    project first ("~/" prefix → HOME). `prompt` (default "go") gets the mock's marker appended
    and is passed as --prompt unless args already contain --prompt. `signal_after=(seconds, signum)`
    sends that signal to the run once, `seconds` after the mock's first request (or after launch
    without a mock), e.g. to interrupt it."""
    home = tempfile.mkdtemp(prefix="ami-h-home-")
    cwd = cwd or tempfile.mkdtemp(prefix="ami-h-proj-")
    for rel, content in (files or {}).items():
        path = os.path.join(home, rel[2:]) if rel.startswith("~/") else os.path.join(cwd, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(content if isinstance(content, str) else json.dumps(content))
    argv = list(AMI)
    if "--prompt" not in args and "-p" not in args and prompt is not False:
        argv += ["--prompt", f"{prompt or 'go'} {mock.marker if mock else ''}".strip()]
    argv += list(args)
    if output_format and "--output-format" not in args:
        argv += ["--output-format", output_format]
    t0 = time.time()
    try:
        if signal_after is None:
            proc = subprocess.run(argv, cwd=cwd, env=base_env(mock, home, env), capture_output=True, text=True,
                                  timeout=timeout, input=stdin, stdin=None if stdin is not None else subprocess.DEVNULL)
        else:
            delay, signum = signal_after
            p = subprocess.Popen(argv, cwd=cwd, env=base_env(mock, home, env), stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, stdin=subprocess.DEVNULL, text=True)
            # Count the delay from the first request the mock receives, not from launch:
            # startup time varies by machine, and a signal that lands before AMI has
            # installed its handlers tests the runtime's default, not AMI.
            stop = threading.Event()

            def deliver():
                if mock is not None:
                    while not mock.requests and p.poll() is None and not stop.wait(0.05):
                        pass
                if not stop.wait(delay) and p.poll() is None:
                    p.send_signal(signum)

            timer = threading.Thread(target=deliver, daemon=True)
            timer.cancel = stop.set
            timer.start()
            try:
                out, err = p.communicate(timeout=timeout)
            except subprocess.TimeoutExpired:
                p.kill()
                out, err = p.communicate()
                raise subprocess.TimeoutExpired(argv, timeout, output=out, stderr=err)
            finally:
                timer.cancel()
            proc = subprocess.CompletedProcess(argv, p.returncode, out, err)
    except subprocess.TimeoutExpired as ex:
        class P:
            returncode = -9
            stdout = (ex.stdout or b"").decode() if isinstance(ex.stdout, bytes) else (ex.stdout or "")
            stderr = "TIMEOUT"
        proc = P()
    r = Result(proc, cwd, home, time.time() - t0)
    if not keep:
        shutil.rmtree(home, ignore_errors=True)
        shutil.rmtree(cwd, ignore_errors=True)
    return r


def emit(status, name, detail=""):
    """One line per check for the shell wrappers: PASS|FAIL|SKIP <name>[\\t<detail>]."""
    print(f"{status} {name}" + (f"\t{detail}" if detail else ""), flush=True)


def check(cond, name, detail=""):
    emit("PASS" if cond else "FAIL", name, "" if cond else detail)
    return bool(cond)
