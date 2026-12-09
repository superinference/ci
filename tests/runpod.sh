#!/bin/bash
# FRITO CI — RunPod control-plane compatibility (released binary vs the REAL RunPod API)
#
# RunPod has changed its API under AMI before (the v1 REST host stopped resolving; pods and
# serverless moved to api.runpod.io/v2 with renamed fields), and every other RunPod test mocks
# fetch with hand-written shapes — so nothing failed until a demo could not create a pod. This
# suite is the product-boundary guard: the RELEASED `ami` talks to the LIVE RunPod API with
# READ-ONLY calls (no pod is created, nothing is billed) and must still understand the answers.
#
#   /provision runpod gpus   — GPU catalog parses into priced entries
#   /provision runpod list   — pod listing parses (no error, count is a number)
#
# Needs RUNPOD_API_KEY (a read-only key is enough). SKIPs cleanly without it, like every other
# key-gated suite here. The offline half of this guard (every request/response field AMI uses vs
# RunPod's published OpenAPI) lives in the ui repo: common/test/provision-runpod-contract.test.ts.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

echo ""
echo "$(bold 'FRITO RunPod — released binary vs the live RunPod API (read-only)')"
echo "$(dim "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)")"
echo "$(dim "Binary: $AMI")"

section "Prerequisites"
for bin in jq curl; do
  command -v "$bin" >/dev/null 2>&1 || { fail "prereq/$bin: not found"; summary; }
  pass "prereq/$bin: available"
done

if [ -z "${RUNPOD_API_KEY:-}" ]; then
  skip "runpod: RUNPOD_API_KEY not set — live API checks skipped"
  summary
  exit 0
fi

# The model provider is irrelevant to a slash command, but the binary still needs a configured one.
# Reuse whatever FRITO provides; fall back to a dummy key (a slash command makes no model call).
export AI_API_KEY="${AI_API_KEY:-ci-dummy-key}" AI_BASE_URL="${AI_BASE_URL:-https://api.openai.com/v1}" AI_MODEL="${AI_MODEL:-gpt-4o-mini}"
WORK=$(mktemp -d -t ami-ci-runpod-XXXXXX); trap 'rm -rf "$WORK" 2>/dev/null || true' EXIT
export HOME="$WORK" SUPERINFERENCE_DATA_DIR="$WORK/.ami"

# `--run-command` prints banner lines before the JSON document; take from the first `{`.
run_cmd() {
  local out
  out=$(cd "$WORK" && timeout 90 $AMI --run-command "$1" --prompt ok --max-turns 1 --permission-mode deny-all --output-format json 2>/dev/null) || true
  printf '%s' "${out#"${out%%\{*}"}"
}

section "RunPod API reachability (spec is public, no key)"
if curl -fsS -m 30 https://api.runpod.io/v2/openapi.json | jq -e '.paths["/v2/pods"] and .paths["/v2/catalog/gpus"]' >/dev/null; then
  pass "api.runpod.io/v2 is up and still documents /v2/pods and /v2/catalog/gpus"
else
  fail "api.runpod.io/v2/openapi.json unreachable or no longer documents pods/catalog — RunPod moved its API again"
fi

section "/provision runpod gpus (live catalog)"
gpus=$(run_cmd "/provision runpod gpus")
err=$(printf '%s' "$gpus" | jq -r '.runCommandResults[0].data.error // empty' 2>/dev/null || true)
n=$(printf '%s' "$gpus" | jq -r '.runCommandResults[0].data.available | length' 2>/dev/null || echo "")
if [ -n "$err" ]; then
  fail "gpus: the released binary could not query RunPod: $err"
elif [ "${n:-0}" -ge 1 ] 2>/dev/null; then
  pass "gpus: $n priced GPU(s) parsed from the live catalog"
  if printf '%s' "$gpus" | jq -e '.runCommandResults[0].data.available | all(.id and (.price | type == "number") and (.vram | type == "number"))' >/dev/null; then
    pass "gpus: every entry has an id, a numeric price and VRAM"
  else
    fail "gpus: entries are missing id/price/vram — RunPod's catalog shape changed"
  fi
else
  fail "gpus: no GPUs parsed from the live catalog (shape changed, or the key lacks access)" "$(printf '%s' "$gpus" | head -c 300)"
fi

section "/provision runpod list (live pods)"
list=$(run_cmd "/provision runpod list")
err=$(printf '%s' "$list" | jq -r '.runCommandResults[0].data.error // empty' 2>/dev/null || true)
cnt=$(printf '%s' "$list" | jq -r '.runCommandResults[0].data.count' 2>/dev/null || echo "")
if [ -n "$err" ]; then
  fail "list: the released binary could not list pods: $err"
elif [[ "$cnt" =~ ^[0-9]+$ ]]; then
  pass "list: pod listing parsed ($cnt pod(s))"
else
  fail "list: no pod count in the result" "$(printf '%s' "$list" | head -c 300)"
fi

summary
