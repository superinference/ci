#!/bin/bash
# Behavioral handler for `relocatedCommands`: command names ami retired (a second name a command used to
# have) and the command that replaced each. Every retired name is run keylessly, all in one process, with
# --run-command; each must answer "replaced by /<replacement>" (a relocated-command result, nothing run),
# and its replacement must be a command the manifest lists.

behave__relocatedCommands() {
  local root name repl first got args=() results
  root=$(mktemp -d -t bh-relocated-XXXXXX); mkdir -p "$root/project" "$root/home"
  while IFS= read -r name; do [ -n "$name" ] && args+=(--run-command "/$name"); done < <(bh_list_items relocatedCommands)
  # shellcheck disable=SC2086
  results=$( cd "$root/project" && timeout 120 env -i PATH="$PATH" HOME="$root/home" AMI_SANDBOX=off \
      AI_API_KEY=x AI_BASE_URL=http://127.0.0.1:9/v1 AI_MODEL=m $AMI --prompt hi "${args[@]}" \
      --max-turns 1 --output-format json 2>/dev/null | jq -c '.runCommandResults[]?' 2>/dev/null )
  rm -rf "$root"
  while IFS= read -r name; do [ -z "$name" ] && continue
    repl=$(bh_item_obj relocatedCommands "$name" | jq -r '.replacement // ""')
    first=${repl%% *}
    got=$(jq -r --arg c "/$name" 'select(.type=="relocated-command" and .data.command==$c) | .data.replacement' <<<"$results" | head -1)
    if [ -z "$repl" ]; then
      bh_fail relocatedCommands "$name" "no replacement in the manifest"
    elif ! jq -e --arg n "$first" '.commands | any(.name==$n)' "$BH_LIVE" >/dev/null; then
      bh_fail relocatedCommands "$name" "points at /$repl, but /$first is not a command in the manifest"
    elif [ "$got" = "/$repl" ]; then
      bh_pass relocatedCommands "$name" "/$name answers \"replaced by /$repl\" and runs nothing; /$first is a command"
    else
      bh_fail relocatedCommands "$name" "/$name should answer replaced by /$repl, got '${got:-no relocated-command result}'"
    fi
  done < <(bh_list_items relocatedCommands)
}
