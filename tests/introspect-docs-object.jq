# Render-ready documentation OBJECT built from a (hermetic, normalized) `ami --introspect`
# manifest. Single source for the docs site (published as docs/ami-introspect-docs.json)
# AND for the documentation gate in introspect-docs.sh, so what is gated is what ships.
#
#   jq -f tests/introspect-docs-object.jq manifest.json
#
# Shape:
#   version, generatedFrom, schemaVersion, dimensionCount
#   commands      — slash commands GROUPED: one entry per command, aliases folded in,
#                   sub-usages nested under `subcommands` (the raw manifest flattens every
#                   "/mcp add …", "/mcp remove …" into its own `commands[]` row, which the
#                   site used to render as dozens of duplicate `/mcp` rows).
#   integrations  — MCP, GPU provisioning (RunPod), and every skill-bundled MCP server
#                   (e.g. pentest → Kali), derived from the manifest — never hand-written.
#   dimensions    — every manifest dimension, verbatim (the full reference), with the
#                   manifest's `documentation`: a description per dimension and per value.

# ── slash commands, grouped ───────────────────────────────────────────────────
# Pass 1: fold aliases. HELP_COMMANDS entries like "/quit, /exit" or
# "/resume, /continue [id or search term]" are expanded by the manifest into CONSECUTIVE
# rows with the same description and DIFFERENT names; collapse them back into one row with
# names[]. The emitter attaches the trailing args only to the LAST alias ("/resume" gets
# "", "/continue" gets "[id …]"), so the folded row keeps whichever args are non-empty.
# (Sub-usages of one command share a name, so they are never folded here.)
def fold_aliases:
  reduce .[] as $c ([];
    if length > 0
       and .[-1].description == $c.description
       and ((.[-1].names | index($c.name)) | not)
       and (.[-1].args == "" or $c.args == "" or .[-1].args == $c.args)
    then .[-1].names += [$c.name]
         | .[-1].args = (if .[-1].args == "" then $c.args else .[-1].args end)
    else . + [ $c + { names: [ $c.name ] } ]
    end);

# Pass 2: group every row by its primary name (first-seen order preserved). The base row
# is the bare "/name" (no args) when present, else the first row; every other row is a
# sub-usage ("/mcp add <name> <command|url>").
def group_commands:
  (.commands // []) | fold_aliases
  | reduce .[] as $r ({ order: [], by: {} };
      ($r.names[0]) as $n
      | if .by[$n] == null then .order += [$n] | .by[$n] = { rows: [], aliases: [] } else . end
      | .by[$n].rows += [$r]
      | .by[$n].aliases = ((.by[$n].aliases + $r.names[1:]) | unique))
  | . as $g
  | [ $g.order[] as $n | $g.by[$n] as $e
      | ( [ $e.rows[] | select(.args == "") ][0] // $e.rows[0] ) as $base
      | {
          name: $n,
          usage: ("/" + $n + (if $base.args == "" then "" else " " + $base.args end)),
          aliases: [ $e.aliases[] | select(. != $n) ],
          description: $base.description,
          options: ($base.options // []),
          supportsNonInteractive: ($base.supportsNonInteractive // false),
          subcommands: [ $e.rows[] | select(. != $base)
                         | { usage: ("/" + $n + (if .args == "" then "" else " " + .args end)),
                             args, description, options: (.options // []) } ]
        } ];

# ── integrations ──────────────────────────────────────────────────────────────
def cmd($cmds; $n): [ $cmds[] | select(.name == $n) ][0];

def integrations($m; $cmds):
  [
    # MCP: the /mcp command family, the `ami mcp …` CLI subcommands, the transports.
    ( cmd($cmds; "mcp") as $c
      | { id: "mcp",
          name: "Model Context Protocol (MCP)",
          kind: "protocol",
          description: ($c.description // null),
          commands: [ $c | select(. != null) ],
          cliSubcommands: [ ($m.subcommands // [])[] | select(.name | test("^mcp( |$)")) ],
          transports: ($m.mcpTransports // []) } ),

    # GPU provisioning (SuperInference /provision; RunPod is the first-class backend).
    ( cmd($cmds; "provision") as $c
      | { id: "provision",
          name: "GPU provisioning (RunPod)",
          kind: "compute",
          description: ($c.description // null),
          commands: [ $c | select(. != null) ],
          backends: ( [ ($c.subcommands // [])[] | .usage
                        | capture("^/provision (?<b>runpod)\\b")?.b ] | unique ) } ),

    # Every MCP server a bundled skill brings online (pentest → kali, browser-automation → browser).
    ( ($m.skills // [])[] as $s
      | ($s.mcpServers // [])[]
      | { id: .name,
          name: ("\(.name) MCP server (via the \($s.name) skill)"),
          kind: "skill-mcp",
          description: ($s.description // null),
          skill: $s.name,
          server: .,
          toolPattern: ("mcp__" + .name + "__*") } )
  ];

# ── object ────────────────────────────────────────────────────────────────────
. as $m
| group_commands as $cmds
| {
    version: ($m.version // null),
    generatedFrom: "ami --introspect",
    schemaVersion: 2,
    dimensionCount: ($m | keys | length),
    commands: $cmds,
    integrations: integrations($m; $cmds),
    dimensions: [ $m | to_entries[] | select(.key != "documentation") | .key as $k | {
      name: .key,
      description: ($m.documentation.dimensions[$k] // null),
      kind: (.value | if type == "array" then "list" elif type == "object" then "object" else "scalar" end),
      value: (if (.value | type) == "array" or (.value | type) == "object" then null else .value end),
      items: (if (.value | type) == "array"
              then [ .value[] | if type == "object" then .
                     else { value: . }
                          + ( ($m.documentation.values[$k] // {})[tostring] as $d
                              | if $d then { description: $d } else {} end )
                     end ]
              else null end),
      fields: (if (.value | type) == "object" then .value else null end)
    } ]
  }
