# nixlab mcp (tools/ops/mcp.nix): a Model Context Protocol server on
# stdin/stdout, one JSON-RPC 2.0 message per line. @TOOLS@: the tools'
# list (names, descriptions, argument schemas), @PROTOCOLS@: the protocol
# versions it speaks, newest first; run_tool (from mcp.nix, before this):
# runs one tool. Every result goes through the same redaction and leak
# guard as nixlab doctor --report (redact.sh), and is refused whole --
# never shown in part -- if anything in it still looks like a secret.

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

send() { printf '%s\n' "$1"; }
reply() {
  # <id> <result: JSON>
  send "$(jq -cn --argjson id "$1" --argjson result "$2" '{jsonrpc: "2.0", id: $id, result: $result}')"
}
fail() {
  # <id> <code> <message>
  send "$(jq -cn --argjson id "$1" --argjson code "$2" --arg message "$3" \
    '{jsonrpc: "2.0", id: $id, error: {code: $code, message: $message}}')"
}

# The lab's nixlab version (its flake.lock), for serverInfo.
version=$(jq -r '.nodes.nixlab.original.ref // .nodes.nixlab.locked.rev // "unknown"' flake.lock 2>/dev/null) || version=unknown

# call <name> <arguments: JSON>: the tool's result (an MCP CallToolResult),
# its output checked first, in $work/result. The tool runs in a subshell
# (its exit or cd stays its own), never reading the protocol's stdin.
call() {
  local name=$1 rc=0 flags l
  # shellcheck disable=SC2034 # read by run_tool's arg (mcp.nix)
  args=$2
  (run_tool "$name") >"$work/out" 2>"$work/err" </dev/null || rc=$?
  # Its progress on stderr only when it failed (it says why there).
  if [[ $rc != 0 ]]; then
    {
      echo
      echo "(exit status $rc)"
      cat "$work/err"
    } >>"$work/out"
  fi
  redact_credentials "$work/out" >"$work/text"
  flags=$(
    leak_lines "$work/text" || true
    credential_lines "$work/text"
  )
  if [[ -n "$flags" ]]; then
    {
      echo "nixlab mcp: refusing to return this result -- the leak guard flagged it (never its content, only where):"
      while IFS= read -r l; do printf '  line %s\n' "$l"; done <<<"$flags"
    } >"$work/text"
    rc=1
  fi
  jq -cn --rawfile text "$work/text" --argjson failed "$([[ $rc == 0 ]] && echo false || echo true)" \
    '{content: [{type: "text", text: $text}], isError: $failed}' >"$work/result"
}

while IFS= read -r line || [[ -n "$line" ]]; do
  [[ -n "${line//[[:space:]]/}" ]] || continue
  if ! jq -e . <<<"$line" >/dev/null 2>&1; then
    fail null -32700 "Parse error"
    continue
  fi
  if ! jq -e 'type == "object" and .jsonrpc == "2.0"' <<<"$line" >/dev/null; then
    fail null -32600 "Invalid Request"
    continue
  fi
  id=$(jq -c '.id // null' <<<"$line")
  method=$(jq -r '.method // ""' <<<"$line")
  # A notification (no id): never answered.
  if ! jq -e 'has("id")' <<<"$line" >/dev/null; then continue; fi
  case "$method" in
    initialize)
      asked=$(jq -r '.params.protocolVersion // ""' <<<"$line")
      reply "$id" "$(jq -cn --arg asked "$asked" --arg version "$version" --argjson speaks '@PROTOCOLS@' '{
        protocolVersion: (if ($speaks | index($asked)) then $asked else $speaks[0] end),
        capabilities: {tools: {listChanged: false}},
        serverInfo: {name: "nixlab", version: $version},
        instructions: "Read-only: the state of this lab through the nixlab CLI (--json), and the nixlab docs. It changes nothing and never returns the value of a secret."
      }')"
      ;;
    ping) reply "$id" '{}' ;;
    tools/list) reply "$id" "$(jq -c '{tools: .}' '@TOOLS@')" ;;
    tools/call)
      name=$(jq -r '.params.name // ""' <<<"$line")
      if ! jq -e --arg n "$name" 'any(.[]; .name == $n)' '@TOOLS@' >/dev/null; then
        fail "$id" -32602 "Unknown tool: $name"
        continue
      fi
      call "$name" "$(jq -c '.params.arguments // {}' <<<"$line")"
      send "$(jq -cn --argjson id "$id" --slurpfile result "$work/result" '{jsonrpc: "2.0", id: $id, result: $result[0]}')"
      ;;
    *) fail "$id" -32601 "Method not found: $method" ;;
  esac
done
