# nixlab mcp: a Model Context Protocol server (stdio), so a coding agent
# (Claude Code, OpenCode, ...) reads the lab's state through structured
# tools instead of scraping the CLI's output. A thin wrapper over the
# read-only commands' --json (tools/ops/mcp.sh speaks the protocol), plus
# nixlab's docs, from this nixlab version's own docs/ (offline, and
# matching what the lab runs). Read-only: no tool changes anything. Every
# result goes through nixlab doctor --report's redaction and leak guard
# (tools/ops/redact.sh) and is refused whole if anything in it still looks
# like a secret. Run from the lab repository: claude mcp add nixlab --
# nixlab mcp.
{
  pkgs,
  lib,
  mkTool,
  statusTool,
  doctorTool,
  secretsTool,
  updateTool,
  logsTool,
  ...
}:

let
  # nixlab's docs pages (Markdown only), for the docs tool.
  docs = lib.fileset.toSource {
    root = ../../docs;
    fileset = lib.fileset.fileFilter (f: f.hasExt "md") ../../docs;
  };
  # An argument that reaches a command line: a name, never an option.
  safe = "^[A-Za-z0-9][A-Za-z0-9 ._@:+/-]*$";
  noArgs = {
    type = "object";
    properties = { };
    additionalProperties = false;
  };
  str = description: {
    type = "string";
    inherit description;
  };
  # Every tool: what tools/list says about it, and run (bash): what it
  # runs, with arg <name> for one of its arguments (empty when not given)
  # and checked <name>: the same, refused unless it's a plain name.
  tools = [
    {
      name = "status";
      description = "The whole lab, live over SSH (nixlab status --json): every node, the apps, the core services, health and handovers. Read-only; can take a while.";
      inputSchema = noArgs;
      run = "nixlab-status --json";
    }
    {
      name = "apps";
      description = "Every app from the repository, without SSH (nixlab status --offline --json): its address, who reaches it, where it runs, its volumes and whether they're backed up.";
      inputSchema = noArgs;
      run = "nixlab-status --offline --json";
    }
    {
      name = "doctor";
      description = "Checks the repository and the machines (nixlab doctor --json): each problem with an id, a severity, how to fix it, and whether nixlab doctor --fix can. Changes nothing.";
      inputSchema = noArgs;
      run = "nixlab-doctor --json";
    }
    {
      name = "secrets_list";
      description = "Every password and key the lab needs (nixlab secrets list --json): its name, where it comes from, and whether it's set. Never a value.";
      inputSchema = noArgs;
      run = "nixlab-secrets list --json";
    }
    {
      name = "update_list";
      description = "The updates available for inputs, charts and images (nixlab update list --json), one per app. Lists only; applies nothing.";
      inputSchema = noArgs;
      run = "nixlab-update list --json";
    }
    {
      name = "logs";
      description = "An app's or a node's recent logs (nixlab logs): an app wherever it runs, a node's errors since boot, or one unit's journal. The last 200 lines; secret-looking values redacted.";
      inputSchema = {
        type = "object";
        properties = {
          target = str "The app or node (its name in vars.nix or its hostname).";
          unit = str "Optional: one systemd unit on a node, or one container of an app on Kubernetes.";
          since = str "Optional: from when, e.g. 1h or 2026-12-01 03:00.";
        };
        required = [ "target" ];
        additionalProperties = false;
      };
      run = ''
        target=$(checked target) && unit=$(checked unit) && since=$(checked since) || exit 2
        [[ -n "$target" ]] || { echo "target is required" >&2; exit 2; }
        opts=()
        [[ -z "$since" ]] || opts+=(--since "$since")
        nixlab-logs "''${opts[@]}" "$target" ''${unit:+"$unit"}
      '';
    }
    {
      name = "docs";
      description = "nixlab's documentation, for the version this lab runs. No arguments: the table of contents (SUMMARY.md). page: one page by its path without .md (e.g. backups, apps/immich). query: the pages that mention it.";
      inputSchema = {
        type = "object";
        properties = {
          page = str "A page's path, without .md (e.g. backups, apps/immich), as the table of contents links it.";
          query = str "Words to find: the pages that mention them (case-insensitive), with the first line that does.";
        };
        additionalProperties = false;
      };
      run = ''
        page=$(checked page) && query=$(arg query) || exit 2
        page=''${page%.md}
        if [[ -n "$page" ]]; then
          [[ "$page" != *..* && -f "${docs}/$page.md" ]] || { echo "No docs page \"$page\": the docs tool without arguments lists them." >&2; exit 1; }
          cat "${docs}/$page.md"
        elif [[ -n "$query" ]]; then
          hits=$(cd "${docs}" && grep -rniF -m 1 -- "$query" . || true)
          [[ -n "$hits" ]] || { echo "No docs page mentions \"$query\"."; exit 0; }
          sed -E 's#^\./##; s#\.md:[0-9]+:#: #' <<<"$hits" | sed -n '1,50p'
        else
          cat "${docs}/SUMMARY.md"
        fi
      '';
    }
  ];
  toolList = pkgs.writeText "nixlab-mcp-tools.json" (
    builtins.toJSON (map (t: { inherit (t) name description inputSchema; }) tools)
  );
in
mkTool {
  name = "mcp";
  runtimeInputs =
    (with pkgs; [
      jq
      coreutils
      gnugrep
      gnused
    ])
    ++ [
      statusTool
      doctorTool
      secretsTool
      updateTool
      logsTool
    ];
  text = ''
    [[ $# == 0 ]] || { echo "usage: nixlab mcp   (a Model Context Protocol server on stdin/stdout, for a coding agent)" >&2; exit 2; }
    # The current call's arguments (JSON), set by call (mcp.sh).
    args='{}'
    arg() { jq -r --arg k "$1" '.[$k] // empty | tostring' <<<"$args"; }
    safe=${lib.escapeShellArg safe}
    checked() {
      local v
      v=$(arg "$1")
      [[ -z "$v" || "$v" =~ $safe ]] || { echo "$1: not a plain name: \"$v\"" >&2; return 2; }
      printf '%s' "$v"
    }
    run_tool() {
      case "$1" in
        ${lib.concatMapStrings (t: ''
          ${t.name})
            ${t.run}
            ;;
        '') tools}
      esac
    }
  ''
  + builtins.replaceStrings [ "@LEAK_GUARD@" ] [ "${../../template/.githooks/pre-commit}" ] (
    builtins.readFile ./redact.sh
  )
  +
    builtins.replaceStrings
      [ "@TOOLS@" "@PROTOCOLS@" ]
      [
        "${toolList}"
        (builtins.toJSON [
          "2025-11-25"
          "2025-06-18"
          "2025-03-26"
          "2024-11-05"
        ])
      ]
      (builtins.readFile ./mcp.sh);
}
