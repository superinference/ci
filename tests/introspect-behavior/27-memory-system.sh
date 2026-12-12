#!/bin/bash
# Behavioral handler for the auto-memory system (`memorySystem`). Every field is
# checked against what the released binary actually does: the system prompt it
# renders (--dump-system-prompt) in a clean HOME with a private memory directory,
# or the rest of the manifest. Fields whose effect only shows inside a live session
# are delegated to the ui test that drives a real Engine.

_mem_prompt() {  # $1 = memory dir, $2 = project dir, $3.. = extra env assignments
  local mem="$1" proj="$2"; shift 2
  # shellcheck disable=SC2086
  ( cd "$proj" && timeout 60 env -i PATH="$PATH" HOME="$BH_MEM_HOME" $ENV_BASE AI_API_KEY=ci-placeholder \
      AMI_MEMORY_DIR="$mem" "$@" $AMI --dump-system-prompt 2>/dev/null )
}

behave__memorySystem() {
  local root mem proj out fld lines i
  root=$(mktemp -d -t bh-mem-XXXXXX)
  BH_MEM_HOME="$root/home"; mem="$root/store/memory"; proj="$root/project"
  mkdir -p "$BH_MEM_HOME" "$proj"

  # 1. Empty store: the memory system is still described, the directory is named
  #    and created ("already exists" must be true), and MEMORY.md is reported empty.
  out=$(_mem_prompt "$mem" "$proj")
  local empty_ok=0
  if grep -q '^## Auto Memory$' <<<"$out" \
     && grep -qF "persistent, file-based memory system at \`$mem\`" <<<"$out" \
     && grep -q 'Your MEMORY.md is currently empty' <<<"$out" && [ -d "$mem" ]; then
    empty_ok=1
  fi

  # 2. Saved memory: MEMORY.md is loaded, the body is not.
  cat > "$mem/tabs.md" <<'EOF'
---
name: tabs
description: prefers tabs
metadata:
  type: feedback
---
BODY-MARKER-7741 use tabs
EOF
  echo '- [Tabs](tabs.md) — prefers tabs' > "$mem/MEMORY.md"
  out=$(_mem_prompt "$mem" "$proj")
  local index_ok=0
  if grep -qF -- '- [Tabs](tabs.md) — prefers tabs' <<<"$out" && ! grep -q 'BODY-MARKER-7741' <<<"$out"; then
    index_ok=1
  fi

  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      dir|dirOverrideEnv)
        [ "$empty_ok" = 1 ] && bh_pass memorySystem "$fld" "prompt names the memory directory set by $(jq -r .memorySystem.dirOverrideEnv "$BH_LIVE") and the binary created it" \
          || bh_fail memorySystem "$fld" "empty-store prompt lacks the memory section, the directory, or did not create it" ;;
      indexFile|promptLoads)
        [ "$index_ok" = 1 ] && bh_pass memorySystem "$fld" "the MEMORY.md line is in the prompt and the memory body is not" \
          || bh_fail memorySystem "$fld" "MEMORY.md not loaded, or a memory body leaked into the system prompt" ;;
      indexMaxLines)
        lines=$(jq -r .memorySystem.indexMaxLines "$BH_LIVE")
        : > "$mem/MEMORY.md"
        for i in $(seq 0 $((lines + 9))); do echo "- [m$i](m$i.md) — entry $i" >> "$mem/MEMORY.md"; done
        out=$(_mem_prompt "$mem" "$proj")
        if grep -qF -- "- [m$((lines - 1))](" <<<"$out" && ! grep -qF -- "- [m$lines](" <<<"$out" && grep -q 'MEMORY.md truncated' <<<"$out"; then
          bh_pass memorySystem "$fld" "a $((lines + 10))-line MEMORY.md is cut at $lines lines with a visible notice"
        else
          bh_fail memorySystem "$fld" "MEMORY.md was not capped at $lines lines with a notice"
        fi
        echo '- [Tabs](tabs.md) — prefers tabs' > "$mem/MEMORY.md" ;;
      disableEnv)
        out=$(_mem_prompt "$mem" "$proj" "$(jq -r .memorySystem.disableEnv "$BH_LIVE")=1")
        grep -q '## Auto Memory' <<<"$out" && bh_fail memorySystem "$fld" "memory section still present with the disable env set" \
          || bh_pass memorySystem "$fld" "setting it removes the memory section" ;;
      setting)
        mkdir -p "$proj/.ami"
        jq -n --arg k "$(jq -r .memorySystem.setting "$BH_LIVE")" '{($k): false}' > "$proj/.ami/config.json"
        out=$(_mem_prompt "$mem" "$proj")
        rm -f "$proj/.ami/config.json"
        grep -q '## Auto Memory' <<<"$out" && bh_fail memorySystem "$fld" "memory section still present with the setting false" \
          || bh_pass memorySystem "$fld" "a project setting of false removes the memory section" ;;
      frontmatter)
        grep -qE '^metadata:$' <<<"$out$(_mem_prompt "$mem" "$proj")" && bh_pass memorySystem "$fld" "the save guidance shows the metadata.type frontmatter" \
          || bh_fail memorySystem "$fld" "save guidance does not show metadata.type frontmatter" ;;
      types)
        out=$(_mem_prompt "$mem" "$proj")
        local missing=""
        while IFS= read -r t; do grep -q "<name>$t</name>" <<<"$out" || missing="$missing $t"; done < <(jq -r '.memorySystem.types[]' "$BH_LIVE")
        [ -z "$missing" ] && bh_pass memorySystem "$fld" "every type is explained in the prompt" || bh_fail memorySystem "$fld" "types missing from the prompt:$missing" ;;
      tools)
        missing=$(jq -r '[.tools[]?.name] as $have | [.memorySystem.tools[] | select(. as $t | $have | index($t) | not)] | join(" ")' "$BH_LIVE")
        [ -z "$missing" ] && bh_pass memorySystem "$fld" "every memory tool is a registered tool" || bh_fail memorySystem "$fld" "not registered: $missing" ;;
      toggleCommand)
        jq -e '(.memorySystem.toggleCommand | ltrimstr("/")) as $c | [.commands[]?.name] | index($c) != null' "$BH_LIVE" >/dev/null \
          && bh_pass memorySystem "$fld" "the toggle is a real slash command" || bh_fail memorySystem "$fld" "toggle command not in commands[]" ;;
      scopes)
        out=$(_mem_prompt "$mem" "$proj")
        grep -q '\*\*private\*\*' <<<"$out" && grep -q '\*\*team\*\*' <<<"$out" && bh_pass memorySystem "$fld" "both scopes are explained in the prompt" \
          || bh_fail memorySystem "$fld" "scopes not explained in the prompt" ;;
      teamDir)
        mkdir -p "$mem/team"; echo '- [Conv](conv.md) — shared' > "$mem/team/MEMORY.md"
        out=$(_mem_prompt "$mem" "$proj")
        grep -qF -- '- [Conv](conv.md) — shared' <<<"$out" && bh_pass memorySystem "$fld" "the team MEMORY.md is loaded as an index" \
          || bh_fail memorySystem "$fld" "team MEMORY.md not loaded" ;;
      maxTopicFiles|memoryBodyMaxLines|memoryBodyMaxBytes|recallPerTurn|recallSnippetMaxChars|indexMaxBytes)
        bh_delegated memorySystem "$fld" "a cap applied inside a live session (write_memory, per-turn recall), not visible in a dumped prompt; driven through a real Engine in common/test/e2e-auto-memory-lifecycle.test.ts and core/core/test/auto-memory-prompt.test.ts" ;;
      *)
        bh_fail memorySystem "$fld" "new memorySystem field without a behavioral check — add one here" ;;
    esac
  done < <(bh_object_fields memorySystem)
  rm -rf "$root"
}
