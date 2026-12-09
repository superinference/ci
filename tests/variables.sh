#!/bin/bash
# FRITO CI — Centralized test configuration
# All tunable values in one place. Every test script sources this via helpers.sh.

# ─── Timeouts ────────────────────────────────────────────────────
# AMI_TIMEOUT: maximum seconds for a single `ami --prompt` invocation.
# Provider/CLI tests use the shorter timeout; agent-feature tests need longer
# because tool-calling round-trips add latency.
AMI_TIMEOUT_SHORT=45       # providers, cli, slash-commands
AMI_TIMEOUT_LONG=150       # agent-features (tool use, multi-turn); slow reasoning
                           # models (gpt-5.6-luna) spend real time per turn in the
                           # container sandbox, so 90s was too tight and caused
                           # false "timed out" skips.

# Probe timeout: how long to wait when probing a provider to see if it's live.
PROBE_TIMEOUT=30

# ─── Max turns ───────────────────────────────────────────────────
# MAX_TURNS_PROBE: used during liveness probes (just needs one successful reply).
MAX_TURNS_PROBE=4
# MAX_TURNS_TOOL: used during tool-use tests (model calls tool, gets result, replies).
# gpt-5.6-luna via /v1/responses can spend extra turns on reasoning before acting.
# Needs ≥6: reasoning → call tool → read result → reasoning → (retry) → reply.
# Raised to 12: complex tools (cron_create, worktree) plus reasoning overhead were
# hitting the 8-turn ceiling and skipping as "max turns exceeded".
MAX_TURNS_TOOL=12

# ─── Binary override ────────────────────────────────────────────
# AMI: path to the ami binary. Defaults to `ami` in PATH.
# Override to test with a fresh esbuild bundle:
#   AMI="node /path/to/cli/dist/superinference.mjs" bash tests/agent-features.sh
AMI="${AMI:-ami}"

# ─── State isolation ─────────────────────────────────────────────
# Redirect ami's per-project RUNTIME state (sessions, tasks, tool-results, journal —
# everything under projectStateDir = <configDir>/projects/<cwd-slug>) into a throwaway
# config dir so running ANY suite never writes junk into the developer's real ~/.ami.
# Many suites spawn `ami` with the real $HOME (see the `env -i … HOME="$HOME"` pattern
# below), which would otherwise litter ~/.ami/projects/<slug>/ on a dev box; CI runners
# are ephemeral so it's a harmless no-op there. resolveConfigDir() honors
# SUPERINFERENCE_DATA_DIR, so this reroutes projectStateDir. It does NOT affect plugin
# or skill discovery (those read $HOME/.ami/plugins + <cwd>/.ami/plugins directly), so
# the impeccable / gentle-ai / skills suites that install into a sandbox $HOME are
# unaffected. Honor an externally-provided value.
if [ -z "${SUPERINFERENCE_DATA_DIR:-}" ]; then
  SUPERINFERENCE_DATA_DIR="$(mktemp -d -t ami-ci-data-XXXXXX)"
fi
export SUPERINFERENCE_DATA_DIR

# ─── Environment baseline ───────────────────────────────────────
# Every `env -i` invocation should include these to suppress TUI chrome and warnings.
# Usage: env -i PATH="$PATH" HOME="$HOME" $ENV_BASE ...
#
# SUPERINFERENCE_DATA_DIR is included so every `env -i … $ENV_BASE` spawn inherits the
# isolated state dir above (env -i wipes the parent env, so it must be named here too).
#
# DOCKER_HOST is propagated when set: ami's default container sandbox
# (AMI_SANDBOX=container) connects to the Docker daemon via DOCKER_HOST, but `env -i`
# wipes it. On a rootless-Docker host (local dev) the socket lives at a non-default
# path (e.g. unix:///run/user/1000/docker.sock) — without DOCKER_HOST the sandbox is
# "unavailable", so every bash/file tool call is blocked and the model loops until it
# times out (surfacing as bogus "transient" skips). CI uses the default socket and
# leaves DOCKER_HOST unset, so the ${DOCKER_HOST:+…} expansion adds nothing there.
ENV_BASE="TERM=dumb SI_NO_SPLASH=1 NODE_NO_WARNINGS=1 SUPERINFERENCE_DATA_DIR=$SUPERINFERENCE_DATA_DIR${DOCKER_HOST:+ DOCKER_HOST=$DOCKER_HOST}"

# ─── Expect (interactive TUI tests) ─────────────────────────────
# Single slash command session
EXPECT_OUTER_TIMEOUT=60    # outer `timeout` wrapper (seconds)
EXPECT_INNER_TIMEOUT=45    # expect's `set timeout` (seconds)
EXPECT_READY_TIMEOUT=30    # longest wait for the TUI composer before typing
EXPECT_CMD_WAIT=5          # sleep after sending a command before /quit

# Multi-command session
EXPECT_MULTI_OUTER_TIMEOUT=120
EXPECT_MULTI_INNER_TIMEOUT=90
EXPECT_MULTI_CMD_WAIT=3    # sleep between sequential commands

# ─── Rate limiting ──────────────────────────────────────────────
MIN_REQUEST_INTERVAL=6     # seconds between generic API calls; higher spacing
                           # reduces 429 rate-limiting during the dense agent-features
                           # run (each test is a multi-turn run = several calls).
GOOGLE_REQUEST_INTERVAL=5  # seconds between Google API calls (stricter quota)
