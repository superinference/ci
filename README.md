# SuperInference CI

[![FRITO Complete Test Suite](https://github.com/superinference/ci/actions/workflows/frito.yml/badge.svg)](https://github.com/superinference/ci/actions/workflows/frito.yml)
[![Introspection Gates](https://github.com/superinference/ci/actions/workflows/introspect.yml/badge.svg)](https://github.com/superinference/ci/actions/workflows/introspect.yml)
[![Publish AMI Docs Object](https://github.com/superinference/ci/actions/workflows/docs-publish.yml/badge.svg?branch=main)](https://github.com/superinference/ci/actions/workflows/docs-publish.yml)
[![OpenShell Container Tests](https://github.com/superinference/ci/actions/workflows/openshell.yml/badge.svg)](https://github.com/superinference/ci/actions/workflows/openshell.yml)

> The introspection gates (introspect-coverage/behavior/docs) have their own workflow and badge above.
>
> GitHub status badges are per **workflow**. The FRITO badge above reflects **all**
> of that workflow's jobs collectively (install, security, config, cli, providers,
> slash-commands ×10, agent-features, skills, swebench, paste, mcp-2025,
> impeccable,
> gentle-ai, pentest-skill, prompt-cache, provider-sdk-parity,
> openrouter-zdr) — it goes red if any single job fails.

End-to-end test suite for [SuperInference AMI](https://www.superinference.org) — tests the released binary installed via the public install script against live provider APIs.

## Test Suites

| Suite | What it tests |
|-------|---------------|
| **Install** | Binary download, PATH, `--version`, `--help` |
| **Security** | No hardcoded keys, gitignore rules, file permissions (`security.sh`) |
| **Config** | `frito.json` schema, provider entries, model fields |
| **CLI** | All flags from `--help`, dynamic coverage gate |
| **Providers** | All providers (auto-sensed from `ami --introspect`) — model discovery, liveness probes, inference + curl streaming/errors/system-prompt/temperature; keyed providers tested, unkeyed skip (`providers.sh`) |
| **Slash Commands** | TUI commands via `expect`, dynamic discovery (sharded ×10) |
| **Agent Features** | Tool execution, sessions, permissions, detached mode, flag coverage gate |
| **Skills** | A real `--skill` run per wired native skill + dynamic coverage gate (`skills.sh`) |
| **Prompt Cache** | Per-provider input-cache verification + cache-capability classification gate (`prompt-cache.sh`) |
| **Provider SDK Parity** | Provider ↔ Vercel AI SDK parity gate — probes each keyed provider's inference shape (`provider-sdk-parity.sh`) |
| **OpenRouter ZDR** | Zero-data-retention vs non-ZDR routing, live (skips without an OpenRouter key) (`openrouter-zdr.sh`) |
| **Pentest Skill** | The `pentest` stance against the real Kali MCP container (nmap/nikto), container isolation, TUI activation (`pentest-mcp.sh`) |
| **SWE-bench** | Runs the `swebench` stance on a real SWE-bench Lite instance, scored pass@1 via the official Docker harness (`swebench.sh`) |
| **Paste** | Large paste collapses to a compact chip in the interactive TUI (bracketed paste over a PTY via `expect`); capability-gated (`paste.sh`) |
| **MCP 2025** | MCP 2025-06-18 client capabilities — cursor pagination, elicitation decline + no-hang, elicitation/sampling capability advertisement, real tool call — validated against a local stdio MCP fixture + mock model (deterministic, no provider key); capability-gated (`mcp-2025.sh`) |
| **Introspect Coverage** | Total completeness gate: diffs `ami --introspect` (201 dims / ~1300 items) against a checked-in baseline — a new dimension, list item, or object field FAILs until acknowledged + tested; a lagging (older-release) binary skips. The 5 capability dims must have an executing suite (`introspect-coverage.sh` + `introspect-baseline.json`) |
| **Introspect Behavior** | Behavioral test for EVERY introspect dimension/feature: each dimension has a `behave__<dim>` handler; each item is asserted behaviorally (env-toggle→introspect round-trips, CLI-value acceptance, object-state consistency) or documented untestable-black-box with a white-box pointer. Unhandled dimension / unreported item FAILs; keyless (`introspect-behavior.sh` + `introspect-behavior/`) |
| **Introspect Docs** | Documentation generatability gate: generates ami's full reference from `--introspect` and FAILs if any dimension renders no doc content, any structured item lacks a `description` (not in the tracked backlog), any `--help` feature is not introspectable (absent from the manifest), the grouped slash-command view has duplicates or undescribed sub-usages, or a required integration (MCP, `/provision` RunPod, Kali MCP via the pentest skill) or the bundled skills are missing. Runs `--introspect` hermetically (clean HOME + project dir, paths normalized) so the emitted docs object is byte-identical across machines (`introspect-docs.sh` + `introspect-docs-object.jq` + `introspect-docs-baseline.json`) |
| **Impeccable** | Consumes the Impeccable design plugin the way Claude Code does — deterministic detector gate (`npx impeccable detect`, no key), skill-copy discovery via `--introspect`, the **detached** `ami plugin marketplace add → install → list` CLI flow with on-disk-effect assertions (registry + installed bundle), the **interactive** `/plugin marketplace add → /plugin install impeccable` flow driven over a real PTY with `expect` (same on-disk effect; capability-gated), and a live `--skill impeccable` run (`impeccable.sh`) |
| **Gentle-AI** | Configures AMI as a first-class agent via the Gentle-AI tool — builds the `gentle-ai` Go CLI, runs `gentle-ai install --agent ami` into a sandbox HOME, and asserts the adapter's write contract (`~/.ami/skills/*/SKILL.md` + `~/.ami/CLAUDE.md`, nothing under the retired `~/.superinference`) as a deterministic keyless gate, then asserts `ami --introspect` consumes those skills (a dual-probe auto-detects AMI's managed root, so it engages once the `~/.ami` release ships and SKIPs cleanly before), plus a live `--skill` run (`gentle-ai.sh`) |
| **OpenShell** | Container build, security scan, in-container test suites |

## Demos

Demo recording (TUI casts, GIFs, the `index.json` manifest, the quality gate and the
issue canary) lives in the **private** `superinference/recorder` repo. Its output is
published to the public [`superinference/demos`](https://github.com/superinference/demos) repo
and indexed by the site. This repo only tests the released build.

## How It Works

1. `ami` is installed fresh from `https://www.superinference.org/install.sh`
2. API keys are passed via `FRITO_JSON` env var from the `AMI_FRITO` GitHub secret -- **never written to disk**
3. Tests discover features dynamically (flags, commands, providers, models)
4. Any discovered feature without a test **fails the suite**
5. Runs daily + on-demand via `workflow_dispatch` (public repo — free GitHub-hosted minutes)

## Running Locally

```bash
# Option A: env var (no file on disk)
export FRITO_JSON='{"enabled":false,"providers":{"openai":{"keys":["sk-..."],"model":"gpt-5.6-luna","tier":"paid"}}}'
bash tests/providers.sh

# Option B: config file
cp frito.example.json frito.json   # fill in real keys
FRITO_CONFIG=$PWD/frito.json bash tests/providers.sh

# Run all suites
for t in install security config cli providers slash-commands agent-features skills prompt-cache provider-sdk-parity openrouter-zdr pentest-mcp mcp-2025 introspect-coverage introspect-behavior introspect-docs impeccable gentle-ai swebench paste; do
  echo "=== $t ==="
  bash "tests/$t.sh"
done
```

## Setup

1. Create the `AMI_FRITO` repository secret with the `FRITO_JSON` content (see `frito.example.json`)
2. The secret is passed as `FRITO_JSON` env var -- credentials never touch disk
3. Workflows run automatically on schedule or trigger manually from the Actions tab

## Dependencies

- `jq` -- JSON parsing
- `expect` -- PTY-based TUI testing (slash-commands suite only)
- `curl` -- API calls and ami installation
