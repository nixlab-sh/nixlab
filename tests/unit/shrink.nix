# nixlab shrink (tools/nodes/shrink.nix), for real in the build sandbox
# against a copy of the template (a cluster of tmaster and tworker), each
# tool built from its own lab: it refuses what can't come along (an app's
# data without per-app backups) and another machine than the first master,
# changing nothing; step 1 turns kubernetes.runsApps off and commits it;
# step 2 waits for each app's takeover on the first master (a stand-in
# ssh answering for it), then turns Kubernetes off, hands the other machine
# to remove-node (a stand-in recording its call), and makes the lab one
# machine.
{
  lib,
  pkgs,
  mkTools,
  mkTestLab,
  testLabArgs,
  testLib,
}:

let
  shrinkOf =
    {
      backups ? true,
      step2 ? false,
    }:
    let
      args = {
        extraCatalog = ../catalog;
        overrides = {
          apps.whoami.enable = true;
          nodes.tmaster.address = "192.168.1.10";
        }
        // lib.optionalAttrs step2 { kubernetes.runsApps = false; }
        // lib.optionalAttrs backups {
          backups = {
            target = "s3://homelab-backup@auto/apps";
            s3Endpoint = "https://s3.example";
            apps.enable = true;
          };
        };
      };
      lab = mkTestLab args;
    in
    "${
      (mkTools {
        inherit (testLabArgs args) vars extraCatalog;
        inherit (lab) catalogApps;
      }).shrink
    }/bin/nixlab-shrink";
  shrink = shrinkOf { };
  noBackups = shrinkOf { backups = false; };
  step2 = shrinkOf { step2 = true; };
  # Records its call.
  removeNode = pkgs.writeShellScript "fake-remove-node" ''echo "remove-node $*" > "$HOME/remove-node.log"'';
  # The first master's takeover status: $HOME/takeover.
  ssh = pkgs.writeShellScriptBin "fake-ssh" ''cat "$HOME/takeover" 2>/dev/null; true'';
  eval = expr: "nix-instantiate --eval -E '(import ./vars.nix).${expr}' 2>/dev/null";
in
{
  tool-shrink = testLib.mkSandboxTest {
    name = "shrink";
    runtimeInputs = with pkgs; [
      git
      nix
    ];
    setup = ''
      cp -r ${../../template} repo && chmod -R u+w repo && cd repo
      git init -q -b main && git config user.email t@t && git config user.name t
      git add -A && git commit -qm init
      export NIXLAB_REMOVE_NODE=${removeNode} NIXLAB_SSH=${ssh}/bin/fake-ssh
    '';
    steps = [
      {
        desc = "without per-app backups it refuses, naming the app whose data would stay behind, and changes nothing";
        succeed = ''
          if ${noBackups} tmaster --yes >out.txt 2>&1; then exit 1; fi
          grep -c 'whoami' out.txt >/dev/null && grep -c 'backups.apps.enable' out.txt >/dev/null
          git diff --quiet
        '';
      }
      {
        desc = "another machine than the first master is refused";
        succeed = ''
          if ${shrink} tworker --dry-run >out.txt 2>&1; then exit 1; fi
          grep -c 'shrink onto it (nixlab shrink tmaster)' out.txt >/dev/null
        '';
      }
      {
        desc = "step 1 --dry-run: the plan, nothing changed";
        succeed = ''
          ${shrink} tmaster --dry-run > plan.txt
          grep -c 'kubernetes.runsApps = false' plan.txt >/dev/null && grep -c 'whoami' plan.txt >/dev/null
          git diff --quiet
        '';
      }
      {
        desc = "step 1: kubernetes.runsApps = false, committed";
        succeed = ''
          ${shrink} tmaster --yes > out.txt
          [ "$(${eval "kubernetes.runsApps"})" = false ]
          [ "$(git log -1 --format=%s)" = 'lab: shrink, step 1: apps leave Kubernetes for tmaster' ]
          git diff --quiet HEAD -- vars.nix
        '';
      }
      {
        desc = "step 2 waits for the app's takeover on tmaster, changing nothing";
        succeed = ''
          echo 'whoami takeover waiting for the retire' > "$HOME/takeover"
          if ${step2} tmaster --yes >out.txt 2>&1; then exit 1; fi
          grep -c 'whoami (waiting)' out.txt >/dev/null
          git diff --quiet && [ ! -e "$HOME/remove-node.log" ]
        '';
      }
      {
        desc = "step 2, once it's restored: Kubernetes off, tworker removed, one machine";
        succeed = ''
          echo 'whoami takeover restored 20261227T000000Z-kubernetes' > "$HOME/takeover"
          ${step2} tmaster --yes > out.txt
          grep -qx 'remove-node tworker --yes' "$HOME/remove-node.log"
          [ "$(${eval "kubernetes.enable"})" = false ]
          [ "$(${eval "profile"})" = '"single"' ]
          if grep -q 'runsApps' vars.nix; then exit 1; fi
          [ "$(git log -1 --format=%s)" = 'lab: shrink to one machine (profile = "single")' ]
          git log --format=%s | grep -cx 'lab: shrink, step 2: Kubernetes off' >/dev/null
        '';
      }
    ];
  };
}
