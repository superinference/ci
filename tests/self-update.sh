#!/bin/bash
# FRITO CI — self-update: `ami update` (check), `ami update --run` (install over the binary), the offline message, a
# failed install, and the startup notice in the TUI.
#
# Nothing reaches the network and the installed ami is never touched: a local releases API stands in for GitHub's
# (AMI_UPDATE_URL, the API base) and a local install script for https://www.superinference.org/install.sh
# (AMI_INSTALL_SCRIPT_URL). The release launcher reports its own path as the binary to replace, so the suite runs a
# COPY of the binary in a temp folder; a bundle run (AMI="node …/superinference.mjs") names a stub there through
# AMI_LAUNCHER_PATH instead. Before installing anything the suite checks, through --introspect, that the binary AMI
# would replace is that temp copy.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

for tool in jq python3 curl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: $tool is required for the self-update tests"
    exit 1
  fi
done

AMI_CMD=${AMI:-ami}
WORK=$(mktemp -d)
SRV_PID=""
cleanup_su() { [ -n "$SRV_PID" ] && kill "$SRV_PID" 2>/dev/null; rm -rf "$WORK"; }
trap cleanup_su EXIT

NEWER=999.999.999
TAG="v$NEWER-1900000000"
mkdir -p "$WORK/srv/releases" "$WORK/bin" "$WORK/home"
printf '{"tag_name":"%s","html_url":"https://example.test/releases/%s"}' "$TAG" "$TAG" > "$WORK/srv/releases/latest"
# install.sh stand-in: like the real script, it writes `ami` into INSTALL_DIR for the tag it is given.
cat > "$WORK/srv/install.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
[ "\${1:-}" = "$TAG" ] || { echo "asked for \${1:-no tag}" >&2; exit 3; }
cat > "\${INSTALL_DIR:?}/ami" <<'X'
#!/bin/sh
echo "ami $NEWER"
X
chmod +x "\$INSTALL_DIR/ami"
EOF
printf '#!/usr/bin/env bash\necho "the install failed on purpose" >&2\nexit 1\n' > "$WORK/srv/install-fails.sh"

cat > "$WORK/server.py" <<'EOF'
import http.server, socketserver, sys, os
os.chdir(sys.argv[1])
class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
s = socketserver.TCPServer(('127.0.0.1', 0), H)
print(s.server_address[1], flush=True)
s.serve_forever()
EOF
python3 -I "$WORK/server.py" "$WORK/srv" > "$WORK/port" &
SRV_PID=$!
for _ in $(seq 1 50); do [ -s "$WORK/port" ] && break; sleep 0.1; done
PORT=$(cat "$WORK/port")
API="http://127.0.0.1:$PORT"

echo ""
echo "$(bold 'Self-update Tests')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"
echo "$(dim "Releases API: $API")"

# ── The binary under test ──
section "binary under test"
REAL=$(env -i PATH="$PATH" HOME="$WORK/home" $AMI_CMD --introspect 2>/dev/null | jq -r '.updateCheck.selfUpdate.binaryPath // empty' || true)
if [ -n "$REAL" ] && [ -f "$REAL" ]; then
  cp "$REAL" "$WORK/bin/ami"
  chmod +x "$WORK/bin/ami"
  RUN=("$WORK/bin/ami")
  RUN_ENV=()
  pass "release binary copied from $REAL"
else
  printf '#!/bin/sh\necho "ami 0.0.1"\n' > "$WORK/bin/ami"
  chmod +x "$WORK/bin/ami"
  read -r -a RUN <<< "$AMI_CMD"
  RUN_ENV=("AMI_LAUNCHER_PATH=$WORK/bin/ami")
  pass "bundle run: AMI_LAUNCHER_PATH names a stub binary"
fi
ORIGINAL_SUM=$(sha256sum "$WORK/bin/ami" | cut -d' ' -f1)

ami_run() { # [ENV=VAL ...] -- args...
  local envs=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  env -i PATH="$PATH" HOME="$WORK/home" "${RUN_ENV[@]}" "${envs[@]}" "${RUN[@]}" "$@" 2>&1
}

TARGET=$(ami_run -- --introspect | jq -r '.updateCheck.selfUpdate.binaryPath' 2>/dev/null || true)
if [ "$TARGET" = "$WORK/bin/ami" ]; then
  pass "an update would replace the temp copy ($TARGET), not the installed ami"
else
  fail "update target" "AMI would replace '$TARGET', expected $WORK/bin/ami; stopping before anything is installed"
  summary
  exit 1
fi
CURRENT=$(ami_run -- --introspect | jq -r '.version // empty' 2>/dev/null || true)
[ -z "$CURRENT" ] && CURRENT=$(ami_run -- --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+[^ ]*' | head -1)

# ── ami update: the check ──
section "ami update (check)"
out=$(ami_run AMI_UPDATE_URL="$API" -- update) && code=0 || code=$?
assert_contains "$out" "AMI v$NEWER is available (you have v$CURRENT)" "names the newer release and the running version"
assert_contains "$out" "Run: ami update --run" "says how to install it"
[ "$code" = 0 ] && pass "exit 0" || fail "exit code" "got $code"

# ── ami update with no route to the releases API ──
section "ami update (offline)"
out=$(ami_run AMI_UPDATE_URL="http://127.0.0.1:9" -- update) && code=0 || code=$?
assert_contains "$out" "Can't check for newer AMI versions" "says it cannot check"
assert_contains "$out" "isn't reachable from this machine" "says why"
assert_contains "$out" "point AMI_UPDATE_URL at a mirror" "says how to fix it"
[ "$code" != 0 ] && pass "a failed check exits non-zero ($code)" || fail "exit code" "expected non-zero"

# ── ami update --run with an install script that fails ──
section "ami update --run (install fails)"
out=$(ami_run AMI_UPDATE_URL="$API" AMI_INSTALL_SCRIPT_URL="$API/install-fails.sh" -- update --run) && code=0 || code=$?
assert_contains "$out" "The update failed" "reports the failure"
assert_contains "$out" "Install by hand with: curl -fsSL $API/install-fails.sh | bash -s -- $TAG" "gives the command to run by hand"
[ "$code" != 0 ] && pass "exits non-zero ($code)" || fail "exit code" "expected non-zero"
[ "$(sha256sum "$WORK/bin/ami" | cut -d' ' -f1)" = "$ORIGINAL_SUM" ] && pass "the binary is untouched" || fail "binary" "changed by a failed install"

# ── ami update --run ──
section "ami update --run (install)"
out=$(ami_run AMI_UPDATE_URL="$API" AMI_INSTALL_SCRIPT_URL="$API/install.sh" -- update --run) && code=0 || code=$?
assert_contains "$out" "Installing AMI v$NEWER into $WORK/bin" "installs into the binary's folder"
assert_contains "$out" "Installed AMI v$NEWER at $WORK/bin/ami" "checks and reports the installed version"
[ "$code" = 0 ] && pass "exit 0" || fail "exit code" "got $code"
v=$("$WORK/bin/ami" --version 2>&1 || true)
assert_contains "$v" "$NEWER" "the binary now reports v$NEWER"

# ── The startup notice in the TUI: a release binary is told to run /update apply; offline, it is told it cannot check ──
section "startup notice in the TUI"
if command -v expect >/dev/null 2>&1; then
  mkdir -p "$WORK/tui"
  if [ -n "$REAL" ]; then
    cp "$REAL" "$WORK/tui/ami"
  else
    printf '#!/usr/bin/env bash\nexec %s "$@"\n' "$AMI_CMD" > "$WORK/tui/ami"
  fi
  chmod +x "$WORK/tui/ami"
  # Each run gets its own HOME: a release check cached by the steps above would answer without a request.
  mkdir -p "$WORK/home-tui-1" "$WORK/home-tui-2"
  out=$(PATH="$WORK/tui:$PATH" HOME="$WORK/home-tui-1" ami_slash "/help" "${RUN_ENV[@]}" AMI_UPDATE_URL="$API" 2>&1 || true)
  assert_contains "$out" "AMI v$NEWER is available (you have v$CURRENT)" "the conversation announces the newer release"
  assert_contains "$out" "Run /update apply, then /restart" "and says to run /update apply, then /restart"
  out=$(PATH="$WORK/tui:$PATH" HOME="$WORK/home-tui-2" ami_slash "/help" "${RUN_ENV[@]}" AMI_UPDATE_URL="http://127.0.0.1:9" 2>&1 || true)
  assert_contains "$out" "Can't check for newer AMI versions" "offline, the conversation says it cannot check"
  assert_contains "$out" "Make sure this machine can reach" "and says what to fix"
else
  skip "startup notice" "needs expect"
fi

summary
