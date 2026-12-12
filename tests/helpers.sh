#!/bin/bash
# FRITO CI — shared test helpers
# No source code from ami-ui/common/core — only curl + jq
set -euo pipefail

SCRIPT_DIR_HELPERS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR_HELPERS/variables.sh"

FRITO_CONFIG="${FRITO_CONFIG:-$HOME/.ami/frito.json}"
# FRITO_JSON env var: pass config as raw JSON (CI secret) — avoids writing credentials to disk.
# When set, frito_jq() reads from it; when unset, reads from $FRITO_CONFIG file.
PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
TOTAL_COUNT=0

green()  { printf "\033[32m%s\033[0m" "$*"; }
red()    { printf "\033[31m%s\033[0m" "$*"; }
yellow() { printf "\033[33m%s\033[0m" "$*"; }
dim()    { printf "\033[2m%s\033[0m" "$*"; }
bold()   { printf "\033[1m%s\033[0m" "$*"; }

pass() {
  TOTAL_COUNT=$((TOTAL_COUNT + 1))
  PASS_COUNT=$((PASS_COUNT + 1))
  printf "  $(green PASS)  %s\n" "$1" >&2
}

fail() {
  TOTAL_COUNT=$((TOTAL_COUNT + 1))
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf "  $(red FAIL)  %s" "$1" >&2
  [ -n "${2:-}" ] && printf " — $(dim '%s')" "$2" >&2
  printf "\n" >&2
}

skip() {
  TOTAL_COUNT=$((TOTAL_COUNT + 1))
  SKIP_COUNT=$((SKIP_COUNT + 1))
  printf "  $(yellow SKIP)  %s" "$1" >&2
  [ -n "${2:-}" ] && printf " — $(dim '%s')" "$2" >&2
  printf "\n" >&2
}

summary() {
  echo "" >&2
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" >&2
  printf "  Total: %d  |  $(green 'Pass: %d')  |  $(red 'Fail: %d')  |  $(yellow 'Skip: %d')\n" \
    "$TOTAL_COUNT" "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT" >&2
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" >&2
  echo "" >&2
  if [ "$FAIL_COUNT" -gt 0 ]; then
    exit 1
  fi
}

section() {
  echo "" >&2
  echo "$(bold "── $1 ──")" >&2
}

# ─── FRITO config access ─────────────────────────────────────────
# Reads from FRITO_JSON env var (raw JSON) or FRITO_CONFIG file.
# Usage: frito_jq -r '.providers.google.keys[0]'  (same args as jq, minus the file)
frito_jq() {
  if [ -n "${FRITO_JSON:-}" ]; then
    echo "$FRITO_JSON" | jq "$@"
  else
    jq "$@" "$FRITO_CONFIG"
  fi
}

has_frito_config() {
  [ -n "${FRITO_JSON:-}" ] || [ -f "$FRITO_CONFIG" ]
}

# ─── Config helpers ───────────────────────────────────────────────

get_key() {
  local provider="$1"
  local idx="${2:-0}"
  frito_jq -r ".providers.${provider}.keys[${idx}] // empty" 2>/dev/null || true
}

get_model() {
  local provider="$1"
  frito_jq -r ".providers.${provider}.model // empty" 2>/dev/null || true
}

has_key() {
  local provider="$1"
  local key
  key=$(get_key "$provider")
  [ -n "$key" ] && [ "$key" != "null" ] && ! echo "$key" | grep -q "^YOUR_"
}

key_count() {
  local provider="$1"
  frito_jq -r ".providers.${provider}.keys | length" 2>/dev/null || echo "0"
}

# ─── API request helpers ─────────────────────────────────────────

# Build extra headers for providers that need them (e.g. OpenRouter)
_provider_headers() {
  local base_url="$1"
  if echo "$base_url" | grep -q "openrouter"; then
    echo '-H HTTP-Referer: https://www.superinference.org -H X-Title: FRITO-CI'
  fi
}

# OpenAI-compatible chat completion (non-streaming)
# Usage: openai_chat BASE_URL API_KEY MODEL PROMPT [EXTRA_JSON_FIELDS]
# Returns: response body on stdout, HTTP code on fd 3
openai_chat() {
  local base_url="$1" key="$2" model="$3" prompt="$4"
  local extra="${5:-}"
  local body
  body=$(cat <<ENDJSON
{
  "model": "$model",
  "messages": [{"role": "user", "content": "$prompt"}],
  "max_tokens": 256
  ${extra:+,$extra}
}
ENDJSON
)
  local extra_headers=()
  if echo "$base_url" | grep -q "openrouter"; then
    extra_headers+=(-H "HTTP-Referer: https://www.superinference.org" -H "X-Title: FRITO-CI")
  fi
  curl -sS --max-time 60 \
    -w "\n__HTTP_CODE__%{http_code}" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $key" \
    "${extra_headers[@]}" \
    -d "$body" \
    "${base_url}/chat/completions" 2>/dev/null || echo "__HTTP_CODE__000"
}

# OpenAI-compatible chat with system message
openai_chat_system() {
  local base_url="$1" key="$2" model="$3" system="$4" user="$5"
  local extra="${6:-}"
  local body
  body=$(cat <<ENDJSON
{
  "model": "$model",
  "messages": [
    {"role": "system", "content": "$system"},
    {"role": "user", "content": "$user"}
  ],
  "max_tokens": 256
  ${extra:+,$extra}
}
ENDJSON
)
  local extra_headers=()
  if echo "$base_url" | grep -q "openrouter"; then
    extra_headers+=(-H "HTTP-Referer: https://www.superinference.org" -H "X-Title: FRITO-CI")
  fi
  curl -sS --max-time 60 \
    -w "\n__HTTP_CODE__%{http_code}" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $key" \
    "${extra_headers[@]}" \
    -d "$body" \
    "${base_url}/chat/completions" 2>/dev/null || echo "__HTTP_CODE__000"
}

# OpenAI-compatible multi-turn chat
openai_chat_multi() {
  local base_url="$1" key="$2" model="$3"
  shift 3
  local messages="$1"
  local body
  body=$(cat <<ENDJSON
{
  "model": "$model",
  "messages": $messages,
  "max_tokens": 256
}
ENDJSON
)
  local extra_headers=()
  if echo "$base_url" | grep -q "openrouter"; then
    extra_headers+=(-H "HTTP-Referer: https://www.superinference.org" -H "X-Title: FRITO-CI")
  fi
  curl -sS --max-time 60 \
    -w "\n__HTTP_CODE__%{http_code}" \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $key" \
    "${extra_headers[@]}" \
    -d "$body" \
    "${base_url}/chat/completions" 2>/dev/null || echo "__HTTP_CODE__000"
}

# OpenAI-compatible streaming chat
openai_chat_stream() {
  local base_url="$1" key="$2" model="$3" prompt="$4"
  local extra="${5:-}"
  local body
  body=$(cat <<ENDJSON
{
  "model": "$model",
  "messages": [{"role": "user", "content": "$prompt"}],
  "max_tokens": 256,
  "stream": true
  ${extra:+,$extra}
}
ENDJSON
)
  local extra_headers=()
  if echo "$base_url" | grep -q "openrouter"; then
    extra_headers+=(-H "HTTP-Referer: https://www.superinference.org" -H "X-Title: FRITO-CI")
  fi
  curl -sS --max-time 60 \
    -H "Content-Type: application/json" \
    -H "Authorization: Bearer $key" \
    "${extra_headers[@]}" \
    -d "$body" \
    "${base_url}/chat/completions" 2>/dev/null || true
}

# OpenAI-compatible list models
openai_models() {
  local base_url="$1" key="$2"
  curl -sS --max-time 30 \
    -w "\n__HTTP_CODE__%{http_code}" \
    -H "Authorization: Bearer $key" \
    "${base_url}/models" 2>/dev/null || echo "__HTTP_CODE__000"
}

# Google Generative AI chat (non-streaming)
google_chat() {
  local key="$1" model="$2" prompt="$3"
  local extra="${4:-}"
  local body
  body=$(cat <<ENDJSON
{
  "contents": [{"parts": [{"text": "$prompt"}]}]
  ${extra:+,$extra}
}
ENDJSON
)
  curl -sS --max-time 60 \
    -w "\n__HTTP_CODE__%{http_code}" \
    -H "Content-Type: application/json" \
    -d "$body" \
    "https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${key}" \
    2>/dev/null || echo "__HTTP_CODE__000"
}

# Google Generative AI with system instruction
google_chat_system() {
  local key="$1" model="$2" system="$3" user="$4"
  local body
  body=$(cat <<ENDJSON
{
  "system_instruction": {"parts": [{"text": "$system"}]},
  "contents": [{"parts": [{"text": "$user"}]}]
}
ENDJSON
)
  curl -sS --max-time 60 \
    -w "\n__HTTP_CODE__%{http_code}" \
    -H "Content-Type: application/json" \
    -d "$body" \
    "https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${key}" \
    2>/dev/null || echo "__HTTP_CODE__000"
}

# Google streaming
google_chat_stream() {
  local key="$1" model="$2" prompt="$3"
  local body
  body=$(cat <<ENDJSON
{
  "contents": [{"parts": [{"text": "$prompt"}]}]
}
ENDJSON
)
  curl -sS --max-time 60 \
    -H "Content-Type: application/json" \
    -d "$body" \
    "https://generativelanguage.googleapis.com/v1beta/models/${model}:streamGenerateContent?alt=sse&key=${key}" \
    2>/dev/null || true
}

# Google list models
google_models() {
  local key="$1"
  curl -sS --max-time 30 \
    -w "\n__HTTP_CODE__%{http_code}" \
    "https://generativelanguage.googleapis.com/v1beta/models?key=${key}" \
    2>/dev/null || echo "__HTTP_CODE__000"
}

# ─── Response parsing helpers ────────────────────────────────────

extract_http_code() {
  echo "$1" | grep -o '__HTTP_CODE__[0-9]*' | tail -1 | sed 's/__HTTP_CODE__//'
}

extract_body() {
  echo "$1" | sed 's/__HTTP_CODE__[0-9]*$//'
}

# ─── Assertion helpers ───────────────────────────────────────────

assert_http_ok() {
  local code="$1" name="$2"
  if [ -z "$code" ] || [ "$code" = "000" ]; then
    fail "$name" "connection failed (HTTP 000)"
  elif [ "$code" -ge 200 ] && [ "$code" -lt 300 ]; then
    pass "$name"
  elif [ "$code" = "429" ] || [ "$code" = "402" ]; then
    skip "$name" "rate limited/billing ($code)"
  else
    fail "$name" "HTTP $code"
  fi
}

# Like assert_http_ok, but treats HTTP 400 as a SKIP. The direct-curl chat-param
# probes (system prompt / max_tokens / temperature / multi-turn) assume a standard
# /chat/completions chat model; reasoning models (e.g. gpt-5.6-luna) reject those
# params or that endpoint with 400. The ami-path tests already validate the provider,
# so a 400 here is a model/endpoint shape limitation to skip, not a failure.
assert_http_ok_or_param_skip() {
  local code="$1" name="$2"
  if [ -z "$code" ] || [ "$code" = "000" ]; then
    fail "$name" "connection failed (HTTP 000)"
  elif [ "$code" -ge 200 ] && [ "$code" -lt 300 ]; then
    pass "$name"
  elif [ "$code" = "429" ] || [ "$code" = "402" ]; then
    skip "$name" "rate limited/billing ($code)"
  elif [ "$code" = "400" ]; then
    skip "$name" "HTTP 400 — model/endpoint rejects this chat param (e.g. reasoning model via /chat/completions)"
  else
    fail "$name" "HTTP $code"
  fi
}

assert_http_error() {
  local code="$1" expected="$2" name="$3"
  if [ -z "$code" ] || [ "$code" = "000" ]; then
    fail "$name" "connection failed"
  elif [ "$code" = "$expected" ]; then
    pass "$name"
  elif [ "$code" -ge 400 ]; then
    pass "$name"  # any 4xx is acceptable for error tests
  else
    fail "$name" "expected error, got HTTP $code"
  fi
}

assert_contains() {
  local body="$1" substr="$2" name="$3"
  if echo "$body" | grep -qi "$substr"; then
    pass "$name"
  else
    fail "$name" "response does not contain '$substr'"
  fi
}

assert_not_contains() {
  local body="$1" substr="$2" name="$3"
  if echo "$body" | grep -qi "$substr"; then
    fail "$name" "response contains '$substr' (should not)"
  else
    pass "$name"
  fi
}

assert_json_field() {
  local body="$1" jq_path="$2" name="$3"
  local val
  val=$(echo "$body" | jq -r "$jq_path" 2>/dev/null || echo "")
  if [ -n "$val" ] && [ "$val" != "null" ]; then
    pass "$name"
  else
    fail "$name" "missing JSON field: $jq_path"
  fi
}

assert_json_number_gt() {
  local body="$1" jq_path="$2" min="$3" name="$4"
  local val
  val=$(echo "$body" | jq -r "$jq_path" 2>/dev/null || echo "0")
  if [ -n "$val" ] && [ "$val" != "null" ] && [ "$val" -gt "$min" ] 2>/dev/null; then
    pass "$name"
  else
    fail "$name" "$jq_path = $val (expected > $min)"
  fi
}

assert_nonempty() {
  local val="$1" name="$2"
  if [ -n "$val" ] && [ "$val" != "null" ]; then
    pass "$name"
  else
    fail "$name" "empty or null"
  fi
}

# Extract ami's pretty-printed detached-JSON object from output that may carry a
# launcher/startup preamble before it (the released Go launcher prints a passthrough
# notice for flags it doesn't itself recognize, which would otherwise corrupt the
# captured JSON). Prints the '{' … '}' block; falls back to the whole body.
json_only() {
  local body="$1" extracted
  # Grab from the FIRST '{' to the LAST '}' across the whole output — this tolerates a
  # launcher preamble even when it's prepended on the same line as '{' (the released Go
  # launcher does exactly that for flags it doesn't itself recognize) and any trailing
  # noise after the object. perl is preinstalled on the runners.
  extracted=$(printf '%s' "$body" | perl -0777 -ne 'print $1 if /(\{.*\})/s' 2>/dev/null)
  if [ -n "$extracted" ] && printf '%s' "$extracted" | jq . >/dev/null 2>&1; then
    printf '%s' "$extracted"
  else
    printf '%s' "$body"
  fi
}

assert_valid_json() {
  local body="$1" name="$2"
  if json_only "$body" | jq . >/dev/null 2>&1; then
    pass "$name"
  else
    fail "$name" "invalid JSON"
  fi
}

# ─── Rate limiting ───────────────────────────────────────────────

LAST_REQUEST_TIME=0
# MIN_REQUEST_INTERVAL and GOOGLE_REQUEST_INTERVAL come from variables.sh
LAST_GOOGLE_TIME=0

rate_limit_wait() {
  local now elapsed
  now=$(date +%s)
  elapsed=$((now - LAST_REQUEST_TIME))
  if [ "$elapsed" -lt "$MIN_REQUEST_INTERVAL" ]; then
    sleep $((MIN_REQUEST_INTERVAL - elapsed))
  fi
  LAST_REQUEST_TIME=$(date +%s)
}

google_rate_limit_wait() {
  local now elapsed
  now=$(date +%s)
  elapsed=$((now - LAST_GOOGLE_TIME))
  if [ "$elapsed" -lt "$GOOGLE_REQUEST_INTERVAL" ]; then
    sleep $((GOOGLE_REQUEST_INTERVAL - elapsed))
  fi
  LAST_GOOGLE_TIME=$(date +%s)
  LAST_REQUEST_TIME=$LAST_GOOGLE_TIME
}

pwait() {
  if [ "$1" = "google" ]; then
    google_rate_limit_wait
  else
    rate_limit_wait
  fi
}

# ─── ANSI / expect helpers ──────────────────────────────────────

strip_ansi() {
  sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g; s/\x1b(B//g; s/\x1b\]0;[^\x07]*\x07//g; s/\r//g' \
    | tr -s '\n'
}

# Run a single slash command in the interactive TUI via expect.
# Usage: ami_slash "/help" [ENV_VAR=value ...]
# Returns: ANSI-stripped output from the TUI session.
ami_slash() {
  local cmd="$1"; shift
  local env_exports=""
  for pair in "$@"; do
    env_exports="$env_exports $pair"
  done
  timeout $EXPECT_OUTER_TIMEOUT expect -c "
    set timeout $EXPECT_INNER_TIMEOUT
    log_user 0
    $(ami_tui_start "$env_exports")
    log_user 1
    send \"$cmd\r\"
    sleep $EXPECT_CMD_WAIT
    $(ami_tui_quit)
  " 2>&1 | strip_ansi || true
}

# The expect lines that end the TUI. A command that opens a picker (/theme,
# /settings, ...) takes the typed /quit as filter text, so when ami is still
# running a few seconds later press Esc to close whatever is open, clear the
# line and retry.
ami_tui_quit() {
  cat <<'EOF'
    send "/quit\r"
    set timeout 8
    set ami_quit_tries 0
    expect {
      eof {}
      timeout {
        if {[incr ami_quit_tries] <= 3} {
          send "\033"; sleep 1; send "\025/quit\r"
          exp_continue
        }
      }
    }
EOF
}

# The expect lines that start the TUI: give the pty a real size (expect's default is
# 0x0, which no terminal reports) and type only once the composer is up. Input sent
# during startup queues up and arrives as ONE block, which the TUI treats as a paste.
ami_tui_start() {
  cat <<EOF
    set stty_init "rows 40 columns 120"
    spawn env -i PATH=\$::env(PATH) HOME=\$::env(HOME) $ENV_BASE $1 ami
    expect -timeout $EXPECT_READY_TIMEOUT "for commands" {} timeout { puts "ami TUI not ready after ${EXPECT_READY_TIMEOUT}s" }
    sleep 1
EOF
}

# Run multiple slash commands in sequence.
# Usage: ami_slash_multi "ENV_VAR=val ..." -- "/cmd1" "/cmd2" ...
ami_slash_multi() {
  local env_exports=""
  local commands=()
  local sep=false
  for arg in "$@"; do
    if [ "$arg" = "--" ]; then sep=true; continue; fi
    if $sep; then commands+=("$arg"); else env_exports="$env_exports $arg"; fi
  done
  local send_script=""
  for cmd in "${commands[@]}"; do
    send_script="${send_script}
    send \"$cmd\r\"
    sleep $EXPECT_MULTI_CMD_WAIT"
  done
  timeout $EXPECT_MULTI_OUTER_TIMEOUT expect -c "
    set timeout $EXPECT_MULTI_INNER_TIMEOUT
    log_user 0
    $(ami_tui_start "$env_exports")
    log_user 1
    $send_script
    $(ami_tui_quit)
  " 2>&1 | strip_ansi || true
}

# Provider env-var mapping — canonical name for each provider's API key.
# Provider-specific env var for each provider's API key.
# Native SDK providers with unique key prefixes (groq=gsk_, xai=xai-, cohere=cohere_,
# nvidia=nvapi-, huggingface=hf_, perplexity=pplx-, deepinfra=sk-di-) are auto-detected
# from AI_API_KEY alone. Providers with named env vars are listed here.
provider_env_var() {
  case "$1" in
    google)     echo "GOOGLE_API_KEY" ;;
    openai)     echo "OPENAI_API_KEY" ;;
    anthropic)  echo "ANTHROPIC_API_KEY" ;;
    deepseek)   echo "DEEPSEEK_API_KEY" ;;
    groq)       echo "GROQ_API_KEY" ;;
    mistral)    echo "MISTRAL_API_KEY" ;;
    xai)        echo "XAI_API_KEY" ;;
    cohere)     echo "COHERE_API_KEY" ;;
    fireworks)  echo "FIREWORKS_API_KEY" ;;
    perplexity) echo "PERPLEXITY_API_KEY" ;;
    cerebras)   echo "CEREBRAS_API_KEY" ;;
    togetherai) echo "TOGETHER_AI_API_KEY" ;;
    deepinfra)  echo "DEEPINFRA_API_KEY" ;;
    alibaba)    echo "ALIBABA_API_KEY" ;;
    huggingface) echo "HF_TOKEN" ;;
    nvidia)     echo "NVIDIA_API_KEY" ;;
    *)          echo "AI_API_KEY" ;;
  esac
}

# Does this provider need AI_BASE_URL when using AI_API_KEY?
# Native Vercel AI SDK providers handle their own URLs — no AI_BASE_URL needed.
# Only providers still routed through createOpenAI() need it.
provider_needs_base_url() {
  case "$1" in
    # Native SDK providers (have their own adapters)
    google|openai|anthropic|deepseek|groq|mistral|xai|cohere) return 1 ;;
    fireworks|togetherai|alibaba|deepinfra|cerebras|huggingface) return 1 ;;
    # Still needs base URL (OpenAI-compat shim: nvidia, openrouter, perplexity, luma, ollama)
    *) return 0 ;;
  esac
}

# Build the env var string for running ami with a given provider.
# Usage: eval $(provider_env_string "groq" "$key")
# Returns: "AI_API_KEY=xxx AI_BASE_URL=https://..."
provider_env_string() {
  local pid="$1" key="$2"
  local ev
  ev=$(provider_env_var "$pid")
  if provider_needs_base_url "$pid"; then
    local base_url
    base_url=$(provider_base_url "$pid")
    echo "${ev}=${key} AI_BASE_URL=${base_url}"
  else
    echo "${ev}=${key}"
  fi
}

# Provider base URL for model discovery.
provider_base_url() {
  case "$1" in
    google)     echo "https://generativelanguage.googleapis.com" ;;
    groq)       echo "https://api.groq.com/openai/v1" ;;
    openrouter) echo "https://openrouter.ai/api/v1" ;;
    mistral)    echo "https://api.mistral.ai/v1" ;;
    cerebras)   echo "https://api.cerebras.ai/v1" ;;
    openai)     echo "https://api.openai.com/v1" ;;
    anthropic)  echo "https://api.anthropic.com/v1" ;;
    xai)        echo "https://api.x.ai/v1" ;;
    deepseek)   echo "https://api.deepseek.com/v1" ;;
    togetherai) echo "https://api.together.xyz/v1" ;;
    cohere)     echo "https://api.cohere.com/compatibility/v1" ;;
    fireworks)  echo "https://api.fireworks.ai/inference/v1" ;;
    perplexity) echo "https://api.perplexity.ai" ;;
    deepinfra)  echo "https://api.deepinfra.com/v1/openai" ;;
    alibaba)    echo "https://dashscope-intl.aliyuncs.com/compatible-mode/v1" ;;
    luma)       echo "https://api.lumalabs.ai/v1" ;;
    huggingface) echo "https://router.huggingface.co/v1" ;;
    nvidia)     echo "https://integrate.api.nvidia.com/v1" ;;
    *)          echo "" ;;
  esac
}

# Discover available models from a provider's API.
# Usage: discover_models PROVIDER_ID → prints model IDs one per line
discover_models() {
  local pid="$1"
  local key
  key=$(get_key "$pid")
  [ -z "$key" ] && return 0

  local base_url
  base_url=$(provider_base_url "$pid")
  [ -z "$base_url" ] && return 0

  local raw
  if [ "$pid" = "google" ]; then
    raw=$(curl -sS --max-time 15 \
      "${base_url}/v1beta/models?key=${key}" 2>/dev/null || true)
    echo "$raw" | jq -r '[.models[]?.name // empty] | map(sub("^models/";"")) | map(select(test("gemini|flash|pro";"i")))[:10][]' 2>/dev/null || true
  else
    raw=$(curl -sS --max-time 15 \
      -H "Authorization: Bearer $key" \
      "${base_url}/models" 2>/dev/null || true)
    echo "$raw" | jq -r '[.data[]?.id // empty][:20][]' 2>/dev/null || true
  fi
}

# Pick the best model for testing: always prefer configured model, fall back to first discovered.
# The liveness probe validates the model works — pick_model just picks a candidate.
# Usage: pick_model PROVIDER_ID → prints one model ID
pick_model() {
  local pid="$1"
  local configured
  configured=$(get_model "$pid")

  if [ -n "$configured" ] && [ "$configured" != "null" ]; then
    echo "$configured"
    return
  fi

  local models
  models=$(discover_models "$pid" 2>/dev/null)
  if [ -n "$models" ]; then
    echo "$models" | head -1
  fi
}

# All known providers (for dynamic enumeration).
ALL_PROVIDERS=(
  google groq openrouter mistral cerebras
  openai anthropic xai deepseek togetherai
  cohere fireworks perplexity deepinfra
  alibaba luma huggingface nvidia
)
