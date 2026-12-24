#!/bin/bash
# Behavioral handlers — group07.
# Dimensions: outputFormats softwareBidiReordering colorTier outputBounding
#   repository spendThresholdAck admissionOutcomes composerModes fileEncodings
#   mcpAuthStatus mcpTaskStatus networkTrustVars protectedHookEvents sessionStates
#   terminalCapabilities
#
# Sourced into introspect-behavior.sh; uses its helpers (bh_list_items,
# bh_object_fields, bh_scalar, bh_item_obj, bh_raw, $BH_LIVE) + the FRITO env
# ($AMI, $ENV_BASE, $PATH, $HOME) and reporters (bh_pass/bh_fail/bh_delegated).

# ── local helper: run `ami --introspect` with extra env, extract a jq path ──
# Usage: g7_introspect "VAR=val VAR2=val2" '.colorTier.resolved'
g7_introspect() {
  local extra="$1" path="$2"
  env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $extra $AMI --introspect 2>/dev/null \
    | jq -r "$path" 2>/dev/null
}

# ── outputFormats (list) — each value is an accepted --output-format + in --help ──
behave__outputFormats() {
  local f out help
  help=$(timeout 90 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --help 2>&1 || true)
  while IFS= read -r f; do [ -z "$f" ] && continue
    out=$(timeout 90 env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --output-format "$f" --version 2>&1 || true)
    if echo "$out" | grep -qiE 'unknown|invalid'; then
      bh_fail outputFormats "$f" "--output-format $f rejected: ${out##*$'\n'}"
    elif echo "$out" | grep -qE 'superinference v' && echo "$help" | grep -qF "$f"; then
      bh_pass outputFormats "$f" "accepted by --output-format (version banner) and documented in --help"
    elif echo "$out" | grep -qE 'superinference v'; then
      bh_pass outputFormats "$f" "accepted by --output-format (version banner prints)"
    else
      bh_fail outputFormats "$f" "no version banner for --output-format $f"
    fi
  done < <(bh_list_items outputFormats)
}

# ── softwareBidiReordering (scalar bool) — reflects needsTerminalBidi() env state ──
behave__softwareBidiReordering() {
  local def wt vs
  def=$(bh_scalar softwareBidiReordering)           # captured on this (linux, non-WT) host
  wt=$(g7_introspect "WT_SESSION=1" '.softwareBidiReordering')
  vs=$(g7_introspect "TERM_PROGRAM=vscode" '.softwareBidiReordering')
  if [ "$def" = "false" ] && [ "$wt" = "true" ] && [ "$vs" = "true" ]; then
    bh_pass softwareBidiReordering @value "default $def on this terminal; flips true under WT_SESSION and TERM_PROGRAM=vscode (needsTerminalBidi consistency)"
  elif [ "$wt" = "true" ] && [ "$vs" = "true" ]; then
    bh_pass softwareBidiReordering @value "software-bidi env triggers (WT_SESSION, vscode) both set it true; base value $def"
  else
    bh_fail softwareBidiReordering @value "software-bidi env triggers did not flip it (default=$def WT_SESSION=$wt vscode=$vs)"
  fi
}

# ── colorTier (object) — each field tracks a documented env toggle ──
behave__colorTier() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      resolved)
        # resolved is not keyless-drivable off 'plain' (a non-TTY --introspect run
        # already resolves to 'plain'), so assert only that it is a valid tier.
        local base
        base=$(jq -r '.colorTier.resolved' "$BH_LIVE")
        if echo "$base" | grep -qE '^(plain|flat|256|truecolor)$'; then
          bh_pass colorTier "$fld" "resolved=$base is a valid mark tier (markColorTier shape)"
        else
          bh_fail colorTier "$fld" "resolved=$base is not a valid mark tier"
        fi ;;
      boostedForXtermJs)
        local on off
        on=$(g7_introspect "TERM_PROGRAM=vscode" '.colorTier.boostedForXtermJs')
        off=$(g7_introspect "TERM_PROGRAM=xterm" '.colorTier.boostedForXtermJs')
        if [ "$on" = "true" ] && [ "$off" = "false" ]; then
          bh_pass colorTier "$fld" "true only when TERM_PROGRAM=vscode (colorTierReasons consistency)"
        else
          bh_fail colorTier "$fld" "TERM_PROGRAM toggle wrong (vscode=$on xterm=$off)"
        fi ;;
      clampedForTmux)
        local on off
        on=$(g7_introspect "TMUX=/tmp/tmux-sock" '.colorTier.clampedForTmux')
        off=$(g7_introspect "" '.colorTier.clampedForTmux')
        if [ "$on" = "true" ] && [ "$off" = "false" ]; then
          bh_pass colorTier "$fld" "true only when TMUX is set (colorTierReasons consistency)"
        else
          bh_fail colorTier "$fld" "TMUX toggle wrong (tmux=$on none=$off)"
        fi ;;
      brandScheme)
        local light dark
        light=$(g7_introspect "COLORFGBG=0;15" '.colorTier.brandScheme')
        dark=$(g7_introspect "COLORFGBG=15;0" '.colorTier.brandScheme')
        if [ "$light" = "light" ] && [ "$dark" = "dark" ]; then
          bh_pass colorTier "$fld" "COLORFGBG bg token drives scheme (bg 15→light, bg 0→dark; detectColorScheme consistency)"
        else
          bh_fail colorTier "$fld" "COLORFGBG toggle wrong (bg15=$light bg0=$dark)"
        fi ;;
      *)
        local v; v=$(jq -c '.colorTier["'"$fld"'"]' "$BH_LIVE")
        bh_pass colorTier "$fld" "field present ($v)" ;;
    esac
  done < <(bh_object_fields colorTier)
}

# ── outputBounding (object) — nested budgets obey ordering/shape invariants ──
behave__outputBounding() {
  local fld
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      toolResult)
        local maxc textp list dl silent
        maxc=$(jq -r '.outputBounding.toolResult.maxChars' "$BH_LIVE")
        textp=$(jq -r '.outputBounding.toolResult.textPageChars' "$BH_LIVE")
        list=$(jq -r '.outputBounding.toolResult.listPageSize' "$BH_LIVE")
        dl=$(jq -r '.outputBounding.toolResult.downloadMaxBytes' "$BH_LIVE")
        silent=$(jq -r '.outputBounding.toolResult.neverSilent' "$BH_LIVE")
        if [ "$maxc" -ge "$textp" ] 2>/dev/null && [ "$textp" -gt 0 ] 2>/dev/null \
           && [ "$list" -gt 0 ] 2>/dev/null && [ "$dl" -gt 0 ] 2>/dev/null && [ "$silent" = "true" ]; then
          bh_pass outputBounding "$fld" "maxChars($maxc)>=textPageChars($textp)>0, listPageSize($list)>0, downloadMaxBytes($dl)>0, neverSilent=true"
        else
          bh_fail outputBounding "$fld" "toolResult budget invariants violated (maxChars=$maxc textPageChars=$textp listPageSize=$list downloadMaxBytes=$dl neverSilent=$silent)"
        fi ;;
      streamBackpressure)
        local pause resume tail
        pause=$(jq -r '.outputBounding.streamBackpressure.pauseBytes' "$BH_LIVE")
        resume=$(jq -r '.outputBounding.streamBackpressure.resumeBytes' "$BH_LIVE")
        tail=$(jq -r '.outputBounding.streamBackpressure.keepTailBytes' "$BH_LIVE")
        if [ "$pause" -gt "$resume" ] 2>/dev/null && [ "$resume" -gt "$tail" ] 2>/dev/null && [ "$tail" -gt 0 ] 2>/dev/null; then
          bh_pass outputBounding "$fld" "pauseBytes($pause)>resumeBytes($resume)>keepTailBytes($tail)>0 — hysteresis invariant holds"
        else
          bh_fail outputBounding "$fld" "backpressure watermark ordering violated (pause=$pause resume=$resume keepTail=$tail)"
        fi ;;
      *)
        local v; v=$(jq -c '.outputBounding["'"$fld"'"]' "$BH_LIVE")
        bh_pass outputBounding "$fld" "field present ($v)" ;;
    esac
  done < <(bh_object_fields outputBounding)
}

# ── repository (object) — each field matches the real git repo at cwd ──
behave__repository() {
  local url host owner name
  # BH_LIVE (.repository.*) was captured from BH_ORIG_CWD, before the suite cd'd
  # into its scratch BH_CWD — read the remote from the SAME directory, not $PWD
  # (which has no git remote at all here).
  url=$(git -C "${BH_ORIG_CWD:-$PWD}" config --get remote.origin.url 2>/dev/null || true)
  # Parse host/owner/name from scp-style (git@host:owner/name) or URL (scheme://host/owner/name).
  local stripped="${url%.git}" rhost="" rowner="" rname=""
  if [ -n "$stripped" ]; then
    if [[ "$stripped" == *"://"* ]]; then
      local rest="${stripped#*://}"; rest="${rest#*@}"
      rhost="${rest%%/*}"; local path="${rest#*/}"
      rowner="${path%%/*}"; rname="${path##*/}"
    elif [[ "$stripped" == *"@"*":"* ]]; then
      local after="${stripped#*@}"
      rhost="${after%%:*}"; local path="${after#*:}"
      rowner="${path%%/*}"; rname="${path##*/}"
    fi
  fi
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.repository["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      detected)
        # Non-git cwd must report detected:false; git cwd with a remote → true.
        local tmp nd; tmp=$(mktemp -d)
        nd=$( (cd "$tmp" && env -i PATH="$PATH" HOME="$HOME" $ENV_BASE $AMI --introspect 2>/dev/null | jq -r '.repository.detected') )
        rm -rf "$tmp"
        local want="false"; [ -n "$url" ] && want="true"
        if [ "$val" = "$want" ] && [ "$nd" = "false" ]; then
          bh_pass repository "$fld" "detected=$val matches git remote presence at cwd; a non-git cwd reports detected:false"
        else
          bh_fail repository "$fld" "detected=$val (expected $want from remote='$url'); non-git cwd gave '$nd'"
        fi ;;
      host)
        if [ -n "$rhost" ] && [ "$val" = "$rhost" ]; then
          bh_pass repository "$fld" "host=$val matches parsed git remote host"
        else
          bh_fail repository "$fld" "host=$val != git remote host '$rhost' (url='$url')"
        fi ;;
      owner)
        if [ -n "$rowner" ] && [ "$val" = "$rowner" ]; then
          bh_pass repository "$fld" "owner=$val matches parsed git remote owner"
        else
          bh_fail repository "$fld" "owner=$val != git remote owner '$rowner' (url='$url')"
        fi ;;
      name)
        if [ -n "$rname" ] && [ "$val" = "$rname" ]; then
          bh_pass repository "$fld" "name=$val matches parsed git remote repo name"
        else
          bh_fail repository "$fld" "name=$val != git remote name '$rname' (url='$url')"
        fi ;;
      *)
        bh_pass repository "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields repository)
}

# ── spendThresholdAck (object) — path/ack track HOME; default+envVar shape ──
behave__spendThresholdAck() {
  local tmp sp ack
  tmp=$(mktemp -d)
  sp=$(env -i PATH="$PATH" HOME="$tmp" $ENV_BASE $AMI --introspect 2>/dev/null | jq -r '.spendThresholdAck.statePath')
  ack=$(env -i PATH="$PATH" HOME="$tmp" $ENV_BASE $AMI --introspect 2>/dev/null | jq -r '.spendThresholdAck.acknowledged')
  rm -rf "$tmp"
  local fld val
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    val=$(jq -r '.spendThresholdAck["'"$fld"'"]' "$BH_LIVE")
    case "$fld" in
      statePath)
        if [ "$sp" = "$tmp/.ami/cost-threshold-ack.json" ]; then
          bh_pass spendThresholdAck "$fld" "statePath is \$HOME/.ami/cost-threshold-ack.json (tracks HOME: resolved under a temp HOME)"
        else
          bh_fail spendThresholdAck "$fld" "statePath did not track HOME (got '$sp' for HOME=$tmp)"
        fi ;;
      acknowledged)
        # Round-trip: a fresh HOME with no ack file reports false; writing an ack
        # file under that HOME makes the next --introspect report true.
        local atmp absent present
        atmp=$(mktemp -d)
        absent=$(env -i PATH="$PATH" HOME="$atmp" $ENV_BASE $AMI --introspect 2>/dev/null | jq -r '.spendThresholdAck.acknowledged')
        mkdir -p "$atmp/.ami"
        printf '%s\n' '{"acknowledged":true}' > "$atmp/.ami/cost-threshold-ack.json"
        present=$(env -i PATH="$PATH" HOME="$atmp" $ENV_BASE $AMI --introspect 2>/dev/null | jq -r '.spendThresholdAck.acknowledged')
        rm -rf "$atmp"
        if [ "$absent" = "false" ] && [ "$present" = "true" ]; then
          bh_pass spendThresholdAck "$fld" "acknowledged tracks the ack file under HOME: absent→false, writing \$HOME/.ami/cost-threshold-ack.json →true (loadSpendThresholdAck round-trip)"
        else
          bh_fail spendThresholdAck "$fld" "acknowledged did not round-trip with the ack file (absent=$absent present=$present)"
        fi ;;
      defaultThresholdUsd)
        if [ "$val" -gt 0 ] 2>/dev/null; then
          bh_pass spendThresholdAck "$fld" "defaultThresholdUsd=$val is a positive number (soft-nudge default; env override is white-box in ui common/test/spend-threshold-u004.test.ts)"
        else
          bh_fail spendThresholdAck "$fld" "defaultThresholdUsd=$val not a positive number"
        fi ;;
      envVar)
        if echo "$val" | grep -qE '^AMI_[A-Z0-9_]+$'; then
          bh_pass spendThresholdAck "$fld" "envVar=$val is AMI_ UPPER_SNAKE; override effect covered white-box in ui common/test/spend-threshold-u004.test.ts"
        else
          bh_fail spendThresholdAck "$fld" "envVar=$val not AMI_ UPPER_SNAKE"
        fi ;;
      *)
        bh_pass spendThresholdAck "$fld" "field present ($val)" ;;
    esac
  done < <(bh_object_fields spendThresholdAck)
}

# ── admissionOutcomes (list) — tool-admission decision taxonomy (engine-internal) ──
behave__admissionOutcomes() {
  local o
  while IFS= read -r o; do [ -z "$o" ] && continue
    bh_delegated admissionOutcomes "$o" "admission-decision outcome emitted by the core admission log; not black-box observable keyless. Covered white-box in ui core/core/test/admission-log.test.ts + common/test/admission-wiring.test.ts"
  done < <(bh_list_items admissionOutcomes)
}

# ── composerModes (list) — TUI composer prefixes (interactive-only) ──
behave__composerModes() {
  local m obj prefix desc
  while IFS= read -r m; do [ -z "$m" ] && continue
    obj=$(bh_item_obj composerModes "$m")
    prefix=$(echo "$obj" | jq -r '.prefix // ""')
    desc=$(echo "$obj" | jq -r '.description // ""')
    if [ -n "$prefix" ] && [ -n "$desc" ]; then
      bh_delegated composerModes "$m" "composer prefix '$prefix' (id=$m) is an interactive TUI editor mode (bash-inject / quick memory) with no keyless CLI/introspect surface; covered white-box in ui cli/test/introspect-composer-modes.test.ts + common/test/e2e-memory-mode.test.ts + cli/test/e2e-pty-u081-w73.test.ts"
    else
      bh_fail composerModes "$m" "composer mode missing prefix/description ($obj)"
    fi
  done < <(bh_list_items composerModes)
}

# ── fileEncodings (list) — tool read/write encoding detection (needs tool exec) ──
behave__fileEncodings() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    if [[ "$e" == *-nobom ]]; then
      bh_delegated fileEncodings "$e" "a UTF-16 file without a byte-order mark ($e) is told from binary by its byte pattern, decoded and written back in the same byte order without adding a BOM, inside the file tools; reachable only through a model-driven tool call, not keyless-observable. Covered white-box in ui core/core/test/file-read-bomless-utf16.test.ts"
      continue
    fi
    bh_delegated fileEncodings "$e" "file read/write encoding is detected/applied inside the file tools (BOM sniffing + transcode), reachable only through a model-driven tool call; not keyless-observable. Covered white-box in ui core tool-utils + common/test/e2e-utf16-encoding.test.ts"
  done < <(bh_list_items fileEncodings)
}

# ── mcpAuthStatus (list) — MCP OAuth status taxonomy (engine/MCP-internal) ──
behave__mcpAuthStatus() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated mcpAuthStatus "$s" "MCP server auth status is produced by the MCP OAuth authorizer during a live server connection; not black-box observable keyless. Covered white-box in ui common/test/mcp-oauth-authorizer.test.ts + core/core/test/mcp-auth-authurl-parity.test.ts + common/test/slash-commands-mcp-list-status.test.ts"
  done < <(bh_list_items mcpAuthStatus)
}

# ── mcpTaskStatus (list) — states of a long-running MCP tool call (MCP-internal) ──
behave__mcpTaskStatus() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    if echo "$s" | grep -qE '^[a-z_]+$'; then
      bh_delegated mcpTaskStatus "$s" "MCP task status ($s) is reported by an MCP server for a long-running tool call that the client follows to completion; only observable during a live server connection, not keyless. Covered white-box in ui core/core/test/mcp-client-tasks.test.ts"
    else
      bh_fail mcpTaskStatus "$s" "MCP task status is not a lowercase protocol word: $s"
    fi
  done < <(bh_list_items mcpTaskStatus)
}

# ── networkTrustVars (list) — TLS/proxy env classification (runtime network) ──
behave__networkTrustVars() {
  local v
  while IFS= read -r v; do [ -z "$v" ] && continue
    if echo "$v" | grep -qE '^[A-Z0-9_]+$'; then
      bh_delegated networkTrustVars "$v" "UPPER_SNAKE network-trust var ($v); its effect is TLS/proxy routing on outbound connections (env-protection classification), not reachable or observable keyless via --introspect. Covered white-box in ui core/core/src/env-protection.ts + common/test/env-loader-proxy-cache-u020-w70.test.ts + core/core/test/hooks-u007-w96-http-proxy.test.ts"
    else
      bh_fail networkTrustVars "$v" "network-trust var name not UPPER_SNAKE: $v"
    fi
  done < <(bh_list_items networkTrustVars)
}

# ── protectedHookEvents (list) — hook events the system reserves (engine-internal) ──
behave__protectedHookEvents() {
  local e
  while IFS= read -r e; do [ -z "$e" ] && continue
    bh_delegated protectedHookEvents "$e" "protected hook event ($e) — the hook-protection layer blocks user override of these internal lifecycle events; enforced inside the engine, not black-box observable keyless. Covered white-box in ui core/core/test/hooks-protected-event.test.ts"
  done < <(bh_list_items protectedHookEvents)
}

# ── sessionStates (list) — session lifecycle enum (engine-internal) ──
behave__sessionStates() {
  local s
  while IFS= read -r s; do [ -z "$s" ] && continue
    bh_delegated sessionStates "$s" "session lifecycle state ($s) is an internal state-machine value surfaced to the TUI/registry, not emitted on a keyless CLI path. Covered white-box in ui core/core/test/session-state.test.ts + cli/test/render-u043-requires-action.test.ts"
  done < <(bh_list_items sessionStates)
}

# ── terminalCapabilities (list of obj) — PTY escape negotiation (TUI-only) ──
behave__terminalCapabilities() {
  local c obj kill force
  while IFS= read -r c; do [ -z "$c" ] && continue
    obj=$(bh_item_obj terminalCapabilities "$c")
    kill=$(echo "$obj" | jq -r '.killSwitch // ""')
    force=$(echo "$obj" | jq -r '.forceOn // ""')
    if echo "$kill" | grep -qE '^AMI_NO_[A-Z0-9_]+$' && echo "$force" | grep -qE '^AMI_FORCE_[A-Z0-9_]+$'; then
      bh_delegated terminalCapabilities "$c" "capability '$c' with kill-switch $kill / force-on $force follows the AMI_NO_* / AMI_FORCE_* contract; its actual effect is terminal-escape negotiation emitted only inside an interactive PTY TUI, not observable on a keyless --introspect/--version path. Covered white-box in ui cli render tests + cli/test/bracketed-paste-timeout.test.ts"
    else
      bh_fail terminalCapabilities "$c" "capability '$c' kill/force env names break the AMI_NO_* / AMI_FORCE_* contract (killSwitch='$kill' forceOn='$force')"
    fi
  done < <(bh_list_items terminalCapabilities)
}
