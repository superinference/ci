#!/bin/bash
# Behavioral handlers for `agentView` (the one list of agents, its vocabulary and where it is shown) and
# `managedLanguageServers` (the language servers ami installs by itself).
#
# agentView: the vocabulary must name things the binary really has (the task tool starts an agent, team_create a team,
# the workflow tool a workflow), and the /agents command must take the forms the surfaces describe; /agents running is
# run keylessly and must return the agent list with the Agents tab as its default tab. How the TUI draws the groups,
# the live line and the Agents tab is driven over a PTY in the ui repo.
#
# managedLanguageServers: each entry must be pinned to an exact version with a known packaging; whether a build
# exists for this machine must agree with the entries. Installing one needs the network and is covered in core.

_av_agents_running() {  # the /agents running result, keyless, as JSON
  local d; d=$(mktemp -d -t bh-agentview-XXXXXX); mkdir -p "$d/project" "$d/home"
  # shellcheck disable=SC2086
  ( cd "$d/project" && timeout 60 env -i PATH="$PATH" HOME="$d/home" AMI_SANDBOX=off AI_API_KEY=x \
      AI_BASE_URL=http://127.0.0.1:9/v1 AI_MODEL=m $AMI --prompt hi --run-command "/agents running" --max-turns 1 \
      --output-format json 2>/dev/null </dev/null ) | jq -c '.runCommandResults[0] // empty' 2>/dev/null
  rm -rf "$d"
}

behave__agentView() {
  local fld ok why res
  res=$(_av_agents_running)
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      description)
        ok=$(jq -r '(.agentView.description | type == "string" and length > 0)' "$BH_LIVE")
        why="a one-line account of the single agent list" ;;
      vocabulary)
        # agent → the task tool, team → team_create, workflow → the workflow tool; no other word.
        ok=$(jq -r '[.tools[]?.name] as $t
          | ([.agentView.vocabulary[].word] | sort) == ["agent","team","workflow"]
            and ($t | index("task") != null) and ($t | index("team_create") != null) and ($t | index("workflow") != null)' "$BH_LIVE")
        why="agent, team and workflow, each backed by its tool (task, team_create, workflow)" ;;
      surfaces)
        # The command surface: /agents takes running, workflows and shells; /agents running returns the list and opens
        # the Agents tab. The live line and the tab itself are drawn by the TUI (ui PTY tests).
        ok=$(jq -r '([.agentView.surfaces[].id] | sort) == ["agentsTab","command","liveLine"]
          and ([.commands[]? | select(.name=="agents") | .args] | first // "" | test("running") and test("workflows") and test("shells"))' "$BH_LIVE")
        [ "$ok" = true ] && ok=$(jq -r 'select(.type=="tasks") | .data.defaultTab == "agents"' <<<"$res")
        [ -n "$ok" ] || ok=false
        why="/agents takes running, workflows and shells, and /agents running returns the agent list with the Agents tab as its default" ;;
      teamGrouping|workflowGrouping|groupKinds)
        bh_delegated agentView "$fld" "how the Agents tab groups a team's or a workflow run's agents is drawn by the TUI while agents run; driven over a PTY with a mock model in cli/test/e2e-pty-agent-groups.test.ts"
        continue ;;
      *)
        bh_fail agentView "$fld" "new agentView field without a behavioral check — add one to tests/introspect-behavior/36-agent-view.sh"
        continue ;;
    esac
    if [ "$ok" = true ]; then bh_pass agentView "$fld" "$why"
    else bh_fail agentView "$fld" "does not hold: $why (manifest: $(jq -c --arg f "$fld" '.agentView[$f]' "$BH_LIVE" | cut -c1-160); /agents running: ${res:0:120})"; fi
  done < <(bh_object_fields agentView)
}

behave__managedLanguageServers() {
  local fld ok why
  while IFS= read -r fld; do [ -z "$fld" ] && continue
    case "$fld" in
      description)
        ok=$(jq -r '(.managedLanguageServers.description | type == "string" and length > 0)' "$BH_LIVE")
        why="says what is installed, when, and the fallback" ;;
      servers)
        # Every entry: a language, a server, an exact version (a release number or date, never a range) and how it
        # ships (an npm package, or one executable per machine).
        ok=$(jq -r '(.managedLanguageServers.servers | length > 0) and all(.managedLanguageServers.servers[];
          (.language|type=="string" and length>0) and (.server|type=="string" and length>0)
          and (.version|test("^[0-9][0-9A-Za-z.+-]*$")) and (.version|test("[*^~<>=| x]")|not)
          and (.packaging|IN("npm","executable")) and (.availableHere|type=="boolean"))' "$BH_LIVE")
        why="each server is pinned to an exact version, with its packaging and whether it can be installed here" ;;
      machineHasBuild)
        # A machine with a build can install at least the npm-packaged servers; one without has none available.
        ok=$(jq -r '.managedLanguageServers as $m | ($m.machineHasBuild|type=="boolean")
          and (if $m.machineHasBuild then any($m.servers[]; .availableHere) else all($m.servers[]; .availableHere|not) end)' "$BH_LIVE")
        why="agrees with which servers can be installed on this machine" ;;
      *)
        bh_fail managedLanguageServers "$fld" "new managedLanguageServers field without a behavioral check — add one to tests/introspect-behavior/36-agent-view.sh"
        continue ;;
    esac
    if [ "$ok" = true ]; then bh_pass managedLanguageServers "$fld" "$why"
    else bh_fail managedLanguageServers "$fld" "does not hold: $why ($(jq -c --arg f "$fld" '.managedLanguageServers[$f]' "$BH_LIVE" | cut -c1-200))"; fi
  done < <(bh_object_fields managedLanguageServers)
}
