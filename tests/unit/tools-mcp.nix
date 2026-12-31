# nixlab mcp (tools/ops/mcp.nix, tools/ops/mcp.sh): the MCP server, driven
# over stdin with real JSON-RPC 2.0, on a fake lab whose nodes answer
# through a fake ssh (as in tools-status.nix's tool-status-json). One of
# its pods carries planted secret-looking strings: they must never come
# back; with LEAK_AGE set, one that can't be redacted line by line (an age
# secret key) refuses the whole result.
{
  baseVars,
  mkTools,
  pkgs,
  testLib,
}:

let
  inherit (mkTools { vars = baseVars; }) mcp;
  ssh = pkgs.writeShellScriptBin "fake-ssh" ''
    cmd="$(${testLib.sshCommand} "''${@: -1}")"
    case "$cmd" in
      *nixos-upgrade*)
        printf 'success Thu 2026-11-26 03:30:00 UTC\n0\n'
        printf 'system-7-link /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-nixos-system-x-26.05 26.05.20261120.abcdef (Yarara)\n'
        ;;
      *"kubectl get nodes -o json"*)
        echo '{"items":[{"metadata":{"name":"tmaster"},"status":{"conditions":[{"type":"Ready","status":"True"}],"nodeInfo":{"kubeletVersion":"v1.30.0","osImage":"NixOS 26.05"}}}]}'
        ;;
      *"kubectl get crd"*) ;;
      *"kubectl get cronjobs -A -o json"*) echo '{"items":[]}' ;;
      *"kubectl get pods -A -o json"*)
        # (the age key's prefix is built, as the leak guard builds it, so
        # this file itself doesn't look like one)
        leak="password=hunterFakePw2 ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        [ -z "''${LEAK_AGE:-}" ] || leak="AGE-SECRET-KEY-$((0 + 1))QFAKEFAKEFAKE"
        printf '{"items":[{"metadata":{"namespace":"myapp","name":"myapp-x %s"},"status":{"phase":"CrashLoopBackOff"}}]}\n' "$leak"
        ;;
      *"kubectl get jobs -A"*) echo '{"items":[]}' ;;
    esac
    exit 0
  '';
  # One JSON-RPC message per line, as an MCP client sends them.
  requests = pkgs.writeText "mcp-requests" ''
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}
    {"jsonrpc":"2.0","method":"notifications/initialized"}
    {"jsonrpc":"2.0","id":2,"method":"tools/list"}
    {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"status","arguments":{}}}
    {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rm_rf","arguments":{}}}
    {"jsonrpc":"2.0","id":5,"method":"no/such/method"}
    {"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"logs","arguments":{"target":"--follow"}}}
    {"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"docs","arguments":{"page":"cli"}}}
    not json
  '';
  status = pkgs.writeText "mcp-status" ''
    {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"status","arguments":{}}}
  '';
  # The response to request <id>, from out.
  res = id: "jq -c 'select(.id == ${id})' out";
in
{
  # Whole-tree for drv-proof (tests/lib.nix markWholeTree): it runs
  # nixlab-mcp (directly or through the nixlab CLI), whose source bundles
  # every docs/*.md (tools/ops/mcp.nix), so any doc edit changes it.
  tool-mcp = testLib.markWholeTree (
    testLib.mkSandboxTest {
      name = "mcp";
      runtimeInputs = [
        mcp
        pkgs.jq
      ];
      setup = "mkdir repo && cd repo && touch flake.nix vars.nix && export NIXLAB_SSH=${ssh}/bin/fake-ssh";
      steps = [
        {
          desc = "answers every request with one JSON-RPC 2.0 line, and nothing else on stdout";
          succeed = ''
            nixlab-mcp < ${requests} > out 2>err
            jq -se 'all(.[]; .jsonrpc == "2.0" and (has("result") != has("error")))' out >/dev/null
            [ "$(jq -s length out)" = 8 ]
          '';
        }
        {
          desc = "a notification gets no answer; a line that isn't JSON a parse error";
          succeed = ''
            [ "$(jq -sc '[.[].id]' out)" = '[1,2,3,4,5,6,7,null]' ]
            [ "$(${res "null"} | jq .error.code)" = -32700 ]
          '';
        }
        {
          desc = "initialize: the protocol version asked for, tools, its name";
          succeed = ''
            ${res "1"} | jq -e '.result.protocolVersion == "2025-06-18" and .result.serverInfo.name == "nixlab" and (.result.capabilities | has("tools"))' >/dev/null
          '';
        }
        {
          desc = "tools/list: the read-only tools, each with an object schema";
          succeed = ''
            [ "$(${res "2"} | jq -c '[.result.tools[].name] | sort')" = '["apps","docs","doctor","logs","secrets_list","status","update_list"]' ]
            ${res "2"} | jq -e 'all(.result.tools[]; .inputSchema.type == "object" and (.description | length > 0))' >/dev/null
          '';
        }
        {
          desc = "tools/call status: nixlab status --json, as text";
          succeed = ''
            ${res "3"} | jq -e '.result.isError == false and .result.content[0].type == "text"' >/dev/null
            ${res "3"} | jq -r '.result.content[0].text' > status.json
            jq -e '.version == 1 and (.nodes | type == "array")' status.json >/dev/null
          '';
        }
        {
          desc = "the planted secrets never come back, redacted";
          succeed = ''
            ! grep -qF hunterFakePw2 out
            ! grep -qF ghp_xxxx out
            jq -e '.health.podsNotRunning[0].name | contains("<redacted>")' status.json >/dev/null
          '';
        }
        {
          desc = "an unknown tool and an unknown method: JSON-RPC errors";
          succeed = ''
            [ "$(${res "4"} | jq .error.code)" = -32602 ]
            [ "$(${res "5"} | jq .error.code)" = -32601 ]
          '';
        }
        {
          desc = "an argument that isn't a plain name is refused, never passed on as an option";
          succeed = ''
            ${res "6"} | jq -e '.result.isError == true and (.result.content[0].text | contains("not a plain name"))' >/dev/null
          '';
        }
        {
          desc = "docs: a page of nixlab's docs, for this version";
          succeed = ''
            ${res "7"} | jq -e '.result.isError == false and (.result.content[0].text | contains("nixlab mcp"))' >/dev/null
          '';
        }
        {
          desc = "something the leak guard can't redact line by line: the whole result refused, never in part";
          succeed = ''
            LEAK_AGE=1 nixlab-mcp < ${status} > leak 2>/dev/null
            jq -e '.result.isError == true and (.result.content[0].text | contains("refusing"))' leak >/dev/null
            ! grep -qF QFAKEFAKEFAKE leak
          '';
        }
      ];
    }
  );
}
