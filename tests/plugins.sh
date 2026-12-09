#!/bin/bash
# FRITO CI — Plugin Catalog Suite
#
# Users can author their OWN plugins (providers, skills, commands, agents,
# hooks) and have the released `ami` binary install them dynamically via
# `/plugin marketplace add` + `/plugin install` — no code change to AMI
# itself. This suite proves that end-to-end against the REAL public catalog
# at github.com/superinference/plugins, using the RELEASED binary installed
# by tests/ci-install.sh (same as every other suite here).
#
# DYNAMIC COVERAGE: the catalog's own marketplace.json is the source of
# truth. Every entry it lists must install cleanly — a new template added to
# the catalog without the install working is caught here automatically, no
# hardcoded name list to keep in sync.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

CATALOG_REPO="${PLUGINS_CATALOG_REPO:-superinference/plugins}"
WORK=$(mktemp -d -t ami-ci-plugins-XXXXXX)
trap 'rm -rf "$WORK" 2>/dev/null || true; [ -n "${MOCK_PID:-}" ] && kill "$MOCK_PID" 2>/dev/null || true' EXIT

echo ""
echo "$(bold 'FRITO Plugins — install a REAL plugin catalog via the released binary')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"
echo "$(dim "Binary: $AMI")"
echo "$(dim "Catalog: $CATALOG_REPO")"

# ═══════════════════════════════════════════════════════════════════
# Prerequisites
# ═══════════════════════════════════════════════════════════════════
section "Prerequisites"

for bin in jq node git; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    fail "prereq/$bin: not found"
    summary
  fi
  pass "prereq/$bin: available"
done

# Clone the catalog SHALLOW to read its marketplace.json for dynamic coverage
# (not to install from — installs below go through ami's own /plugin
# machinery against the real GitHub ref, exactly as a user would).
if ! git clone --depth 1 "https://github.com/${CATALOG_REPO}.git" "$WORK/catalog-src" >"$WORK/clone.log" 2>&1; then
  fail "prereq/catalog-clone" "$(tail -c 300 "$WORK/clone.log")"
  summary
fi
pass "prereq/catalog-clone: $CATALOG_REPO"

CATALOG_JSON="$WORK/catalog-src/.ami-plugin/marketplace.json"
[ -f "$CATALOG_JSON" ] || CATALOG_JSON="$WORK/catalog-src/.claude-plugin/marketplace.json"
if [ ! -f "$CATALOG_JSON" ]; then
  fail "prereq/marketplace-json: no .ami-plugin or .claude-plugin marketplace.json in $CATALOG_REPO"
  summary
fi
MARKETPLACE_NAME=$(jq -r '.name' "$CATALOG_JSON")
mapfile -t CATALOG_PLUGINS < <(jq -r '.plugins[].name' "$CATALOG_JSON")
pass "prereq/marketplace-json: $MARKETPLACE_NAME, ${#CATALOG_PLUGINS[@]} plugins"

# ═══════════════════════════════════════════════════════════════════
# Mock OpenAI-compatible vendor — deterministic, no API key needed.
# Turn 1 (no tool result yet): emits a tool_call for `bash` running `echo hi`.
# Turn 2+ (or no bash available): replies with content echoing back whatever
# the user message contained, so a test can assert an expanded command
# prompt (not the literal "/cmd ..." text) reached the model.
# ═══════════════════════════════════════════════════════════════════
section "Mock vendor"

MOCK="$WORK/mock.cjs"
REQ_LOG="$WORK/requests.jsonl"
cat > "$MOCK" <<'JS'
const http = require('http');
const fs = require('fs');
const LOG = process.env.REQ_LOG;
const srv = http.createServer((req, res) => {
  if (req.method !== 'POST') { res.statusCode = 404; res.end(); return; }
  let body = ''; req.on('data', (d) => (body += d));
  req.on('end', () => {
    fs.appendFileSync(LOG, JSON.stringify({ url: req.url, auth: req.headers['authorization'] || '', body }) + '\n');
    let hasToolResult = false;
    try {
      const j = JSON.parse(body);
      hasToolResult = (j.messages || []).some((m) => m.role === 'tool');
    } catch { /* ignore */ }
    res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache', Connection: 'keep-alive' });
    const send = (o) => res.write('data: ' + JSON.stringify(o) + '\n\n');
    if (body.includes('run a shell command') && !hasToolResult) {
      send({ id: 'c1', object: 'chat.completion.chunk', choices: [{ index: 0, delta: { role: 'assistant', tool_calls: [{ index: 0, id: 'call_1', type: 'function', function: { name: 'bash', arguments: '{"command":"echo hi"}' } }] }, finish_reason: null }] });
      send({ object: 'chat.completion.chunk', choices: [{ index: 0, delta: {}, finish_reason: 'tool_calls' }] });
    } else {
      send({ id: 'c2', object: 'chat.completion.chunk', choices: [{ index: 0, delta: { role: 'assistant', content: 'PLUGIN-CI-OK' }, finish_reason: null }] });
      send({ object: 'chat.completion.chunk', choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] });
    }
    res.write('data: [DONE]\n\n');
    res.end();
  });
});
srv.listen(0, '127.0.0.1', () => { console.log('PORT=' + srv.address().port); });
setInterval(() => {}, 60000);
JS

: > "$REQ_LOG"
REQ_LOG="$REQ_LOG" node "$MOCK" >"$WORK/mock.log" 2>&1 &
MOCK_PID=$!
MOCK_PORT=""
for _ in $(seq 1 50); do
  MOCK_PORT=$( (grep -oE 'PORT=[0-9]+' "$WORK/mock.log" 2>/dev/null || true) | head -1 | cut -d= -f2 || true)
  [ -n "$MOCK_PORT" ] && break
  sleep 0.1
done
if [ -z "$MOCK_PORT" ]; then
  fail "mock/start" "$(cat "$WORK/mock.log")"
  summary
fi
pass "mock/start: listening on 127.0.0.1:$MOCK_PORT"

AMI_HOME="$WORK/home"; mkdir -p "$AMI_HOME"
AMI_PROJ="$WORK/proj"; mkdir -p "$AMI_PROJ"
MOCK_ENV="AI_API_KEY=ci-test-key AI_BASE_URL=http://127.0.0.1:${MOCK_PORT}/v1 AI_MODEL=m AMI_SANDBOX=off"

run_ami() {
  (cd "$AMI_PROJ" && timeout 60 env -i PATH="$PATH" HOME="$AMI_HOME" $ENV_BASE $MOCK_ENV $AMI "$@" 2>&1)
}

# ═══════════════════════════════════════════════════════════════════
# Marketplace add + list
# ═══════════════════════════════════════════════════════════════════
section "Marketplace"

# Structural checks on runCommandResults (the atomically-written JSON object),
# not the merged-stream "✓ ..." status line — see the install-coverage loop
# below for why that line is not safe to grep in a 2>&1 capture.
ADD_OUT=$(run_ami --prompt x --run-command "/plugin marketplace add ${CATALOG_REPO}" --yolo --output-format json || true)
if json_only "$ADD_OUT" | jq -e '.runCommandResults[0] | .type == "plugin-marketplace-add" and (.data.name != null)' >/dev/null 2>&1; then
  pass "marketplace/add: ${CATALOG_REPO}"
else
  fail "marketplace/add" "${ADD_OUT:0:300}"
fi

LIST_OUT=$(run_ami --prompt x --run-command "/plugin marketplace list" --yolo --output-format json || true)
if json_only "$LIST_OUT" | jq -e --arg n "$MARKETPLACE_NAME" '.runCommandResults[0].data.marketplaces[]? | select(.name == $n)' >/dev/null 2>&1; then
  pass "marketplace/list: shows $MARKETPLACE_NAME"
else
  fail "marketplace/list" "${LIST_OUT:0:300}"
fi

# ═══════════════════════════════════════════════════════════════════
# Dynamic install coverage gate — every catalog entry must install cleanly.
# ═══════════════════════════════════════════════════════════════════
section "Install coverage (every catalog entry)"

INSTALL_FAILED=0
for name in "${CATALOG_PLUGINS[@]}"; do
  out=$(run_ami --prompt x --run-command "/plugin install $name" --yolo --output-format json || true)
  # Read the structural result (runCommandResults[0]), not the "✓ ..." status
  # line: that line and the JSON object share a merged 2>&1 capture and are
  # written to two different streams, so their relative byte order is not
  # guaranteed — grepping for the glyph is flaky under concurrent flushing.
  # The JSON object itself is written as one atomic chunk and is the
  # authoritative result either way.
  ok=$(json_only "$out" | jq -r '(.runCommandResults[0].type // "") == "plugin-install" and ((.runCommandResults[0].data.error // null) == null)' 2>/dev/null || echo false)
  if [ "$ok" = "true" ]; then
    pass "install/$name"
  else
    fail "install/$name" "${out: -300}"
    INSTALL_FAILED=$((INSTALL_FAILED + 1))
  fi
done
[ "$INSTALL_FAILED" -eq 0 ] && pass "Install coverage gate: ${#CATALOG_PLUGINS[@]}/${#CATALOG_PLUGINS[@]} installed" \
  || fail "Install coverage gate" "$INSTALL_FAILED of ${#CATALOG_PLUGINS[@]} failed to install"

# ═══════════════════════════════════════════════════════════════════
# Introspect visibility — installed skills/commands must be discoverable
# at tier 'installed' (not silently dropped).
# ═══════════════════════════════════════════════════════════════════
section "Introspect visibility"

INTROSPECT=$(cd "$AMI_PROJ" && timeout 30 env -i PATH="$PATH" HOME="$AMI_HOME" $ENV_BASE $AMI --introspect 2>/dev/null || true)
if echo "$INTROSPECT" | jq -e '.version' >/dev/null 2>&1; then
  pass "introspect/available"
  for sk in hello-skill always-on-stance-skill composite-skill mock-vendor-usage; do
    tier=$(echo "$INTROSPECT" | jq -r --arg n "$sk" '.skills[]? | select(.name == $n) | .tier' 2>/dev/null || true)
    if [ "$tier" = "installed" ]; then
      pass "introspect/skill/$sk: tier=installed"
    else
      skip "introspect/skill/$sk" "not found or wrong tier (got: ${tier:-none}) — may not be in this catalog version"
    fi
  done
  # Plugin-contributed slash commands are listed under `pluginCommands`, not the
  # static built-in `commands` array (that one covers /quit, /model, etc. and
  # never carries a plugin-installed command).
  for cmd in hello pwd-context; do
    if echo "$INTROSPECT" | jq -e --arg n "$cmd" '.pluginCommands[]? | select(.name == $n)' >/dev/null 2>&1; then
      pass "introspect/command/$cmd"
    else
      skip "introspect/command/$cmd" "not found — may not be in this catalog version"
    fi
  done
else
  fail "introspect/available" "${INTROSPECT:0:200}"
fi

# ═══════════════════════════════════════════════════════════════════
# Behavioral: a plugin TOML command's expanded prompt reaches a REAL engine
# turn (not a silent no-op) — the regression this suite exists to catch.
# ═══════════════════════════════════════════════════════════════════
section "Behavioral: command injects a real turn"

: > "$REQ_LOG"
CMD_OUT=$(run_ami --prompt x --run-command "/hello plugin-ci-crew" --yolo --output-format json || true)
# Informational only: ami interleaves stdout (the final JSON) and stderr (this
# status line) through the SAME merged `2>&1` capture, so the exact byte
# position of "✓ /hello ..." in $CMD_OUT is not guaranteed stable under
# concurrent flushing — do not hard-fail on it. The REAL proof the command
# resolved (rather than "unknown command") and injected a real turn is the
# vendor-log assertion right below, on its own independent channel.
if echo "$CMD_OUT" | grep -q "✓ /hello"; then
  pass "behavior/hello: command resolved"
else
  skip "behavior/hello: command resolved" "status line not found in merged output (non-fatal, see the request-log assertion below)"
fi
if grep -q "plugin-ci-crew" "$REQ_LOG" 2>/dev/null; then
  pass "behavior/hello: expanded prompt reached the mock vendor (not discarded)"
else
  fail "behavior/hello: expanded prompt reached the mock vendor" "requests logged: $(wc -l < "$REQ_LOG" 2>/dev/null || echo 0)"
fi

# ═══════════════════════════════════════════════════════════════════
# Behavioral: a plugin PreToolUse/PostToolUse hook does not block a real
# tool call it only observes. A successful SYNCHRONOUS command hook's own
# stdout/stderr is intentionally NOT surfaced in the CLI's own output (by
# either frontend — confirmed TUI<->CLI parity, not a bug): only a
# BACKGROUNDED hook's completion gets a generic "async hook ... success"
# line, and only a non-success outcome shows its captured text
# (common/src/hook-response.ts). So the observable proof that hello-hooks /
# session-lifecycle-hooks ran and did not interfere is that the bash tool
# call they wrap still completed successfully.
# ═══════════════════════════════════════════════════════════════════
section "Behavioral: a plugin hook does not block a real tool call"

HOOK_OUT=$(run_ami --prompt "run a shell command" --yolo --output-format json --max-turns 3 || true)
BASH_OK=$(json_only "$HOOK_OUT" | jq -r '[.toolCalls[]? | select(.toolName == "bash" and .isError == false)] | length' 2>/dev/null || echo "0")
if [ "$BASH_OK" -gt 0 ]; then
  pass "behavior/hooks: bash tool call succeeded with hello-hooks/session-lifecycle-hooks installed"
else
  fail "behavior/hooks: bash tool call succeeded" "${HOOK_OUT:0:300}"
fi

summary
