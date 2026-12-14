# What `ami --introspect` must not publish, as a list of {path, kind, match}.
#
# The manifest drives these tests and the reference on superinference.org/docs, so
# its text is public. It describes what AMI does in terms a user can act on, and
# never frames AMI as a copy of another tool, points into source code (file names,
# line numbers, private module paths), names internal functions or classes a user
# never sees, or carries work-tracking ids. The same rules run in the ui repo's
# test/_doc-leaks.ts on every build; this file applies them to each release.
#
# A camelCase or Class.member word passes only when a user can meet it: a key or a
# value the manifest publishes, a word inside <placeholder> brackets, a literal the
# user types or reads (inside `code`, "quotes" or {{…}}, unless written as a call),
# or one of the public names below. A file name may appear as an example in the
# tool prompts the model reads.
#
# Usage: jq -f introspect-doc-leaks.jq manifest.json   → [] when clean

def branding: [
  ["\\bparity\\b", "i"], ["\\bthe reference\\b", "i"], ["\\breference['’]s\\b", "i"],
  ["\\breference[- ](?:parity|impl\\w*|tool|agent|cli|source|behaviou?r)\\b", "i"],
  ["\\bCC\\b", ""], ["Claude Code", ""], ["\\bmirror\\w*\\s+(?:the\\s+)?(?:reference|upstream|CC|Claude)\\b", "i"],
  ["\\b(?:upstream|original) (?:implementation|tool|agent|CLI)\\b", "i"]
];
def file_name: "\\b[\\w-]+\\.(?:ts|tsx|mts|cts)\\b";
def source: [["\\b(?:common|core|cli|vscode)/(?:src|core|test|swarm)\\b", ""], [file_name, ""], ["\\bL\\d+-L?\\d+\\b", ""]];
def tracking: [["\\b[UW]\\d{3}[a-z]?\\b", ""], ["\\bw\\d{2,3}\\b", ""], ["\\bT\\d-\\d+\\b", ""], ["\\bF-ORCH\\b", ""],
  ["\\b(?:another|this|a later) wave\\b", "i"]];
def public_names: ["iTerm2", "GitHub", "GitLab", "RunPod", "SuperInference", "OpenAI", "OpenRouter", "OpenTelemetry",
  "WebSocket", "CommonJS", "JavaScript", "TypeScript", "macOS", "mTLS", "vLLM", "ConEmu", "WezTerm", "JetBrains", "SemVer",
  "SigV4", "PowerShell", "NoProfile", "NonInteractive", "NoLogo", "fsSL", "DeepSeek", "LiteLLM", "HuggingFace", "OAuth",
  "PyPI", "DevTools", "GNOME", "KDE", "WSL", "xAI"];
# Text read as an API contract rather than prose: tool prompts, flagged code, hook
# payload fields, the model catalog, skills people wrote, and command syntax.
def contract_text: "^\\$\\.(?:securityPatterns\\b|tools\\[\\d+\\]\\.description$|providers\\b|skills\\b|hookEventCatalog\\[\\d+\\]\\.description$|commands\\[\\d+\\]\\.args$)";
def literal: "`[^`]*`|\"[^\"]*\"|\\{\\{[^{}]*\\}\\}";
def ident: "\\b(?:[a-z][a-z0-9]*(?:[A-Z][a-z0-9]*)+|[A-Z][a-z0-9]+(?:[A-Z][a-z0-9]*)+)(?:\\.[a-z][A-Za-z0-9]*)*\\b";

def path_string: "$" + (map(if type == "number" then "[\(.)]" else ".\(.)" end) | join(""));

# First match of each kind in a string (one leak per kind, like the ui check).
def first_of($rules; $kind; $path):
  first($rules[] as $r | select($r[0] != file_name or (($path | test(contract_text)) and ($path | startswith("$.tools[")) | not))
        | (match($r[0]; $r[1])? // empty) | {path: $path, kind: $kind, match: .string}) // empty;

. as $m
| ([ $m | .. | objects | keys_unsorted[] ]
   + [ $m | .. | strings | gsub("<[^<>]*>"; "") | sub("\\.+$"; "") | select(test("^[A-Za-z][\\w.-]*$")) ]
   | map(., split(".")[]) | map({(.): true}) | add // {}) as $known
| (public_names | map({(.): true}) | add) as $public
| def named($w): $public[$w] or ($w | split(".") | all(. as $p | $known[$p]));
[
  # Keys: a key may not say "parity".
  ( path(.. | objects) as $p | $m | getpath($p) | keys_unsorted[] as $k
    | select($k | test("parity"; "i"))
    | {path: (($p + [$k]) | path_string), kind: "branding", match: $k} ),
  # String values.
  ( paths(strings) as $p | ($p | path_string) as $path | ($m | getpath($p)) as $text
    | ( ($text | first_of(branding; "branding"; $path)),
        ($text | first_of(source; "source"; $path)),
        ($text | first_of(tracking; "tracking"; $path)),
        ( select($path | test(contract_text) | not)
          | ( ($text | gsub(literal; " ") | gsub("<[^<>]*>"; " ") | [match(ident; "g").string][]
               | select(named(.) | not) | {path: $path, kind: "internal-name", match: .}),
              ($text | [match(literal; "g").string][] | gsub("<[^<>]*>"; " ") as $lit
               | [$lit | match(ident; "g")][]
               | select(($lit[(.offset + .length):] | test("^\\s*\\(")) and (named(.string) | not))
               | {path: $path, kind: "internal-name", match: (.string + "(")}) ) ) ) )
]
