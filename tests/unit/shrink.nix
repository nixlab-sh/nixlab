# nixlab shrink (tools/nodes/shrink.nix), for real in the build sandbox
# against a copy of the template with a cluster of tmaster and tworker,
# each tool built from its own lab (its plan and holds are the lab's own:
# mkNixlab's size.preview.shrink): its dry run is the plan, in order, and
# what would hold it (an app's data without per-app backups), which it
# refuses to push, changing nothing; another machine than the first master
# is refused; it asks first; and otherwise (--yes) it makes the declarative
# change in one go - profile = "single", Kubernetes off,
# kubernetes.retire = true, tworker's entry and hosts/tworker/ gone - and
# commits it. The lab does the rest by itself
# (modules/size: tests/unit/size.nix, tests/vm/shrink.nix).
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
    }:
    let
      args = {
        extraCatalog = ../catalog;
        overrides = {
          apps.whoami.enable = true;
          cloudflare.enable = false;
          dns.enable = false;
          nodes.tmaster.address = "192.168.1.10";
        }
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
        inherit (lab) catalogApps size;
      }).shrink
    }/bin/nixlab-shrink";
  shrink = shrinkOf { };
  noBackups = shrinkOf { backups = false; };
  eval = expr: "nix-instantiate --eval --strict --json -E '(import ./vars.nix).${expr}' 2>/dev/null";
in
{
  tool-shrink = testLib.mkSandboxTest {
    name = "shrink";
    runtimeInputs = with pkgs; [
      git
      nix
      jq
    ];
    setup = ''
      cp -r ${../../template} repo && chmod -R u+w repo && cd repo
      sed -i '/^  nodes = {$/a\    tmaster = { hostname = "tmaster"; master = true; address = "192.168.1.10"; };\n    tworker = {\n      hostname = "tworker";\n      master = false;\n    };' vars.nix
      mkdir -p hosts/tmaster hosts/tworker
      touch hosts/tmaster/hardware-configuration.nix hosts/tworker/hardware-configuration.nix
      git init -q -b main && git config user.email t@t && git config user.name t
      git add -A && git commit -qm init
      [ "$(${eval "nodes"} | jq -c 'keys')" = '["tmaster","tworker"]' ]
    '';
    steps = [
      {
        desc = "without per-app backups its plan says what would hold it, and it refuses to push that, changing nothing";
        succeed = ''
          ${noBackups} tmaster --dry-run > plan.txt
          grep -c 'It would hold there' plan.txt >/dev/null
          grep -c 'whoami' plan.txt >/dev/null && grep -c 'backups.apps.enable' plan.txt >/dev/null
          if ${noBackups} tmaster --yes >out.txt 2>&1; then exit 1; fi
          grep -c 'Fix these' out.txt >/dev/null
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
        desc = "--dry-run: the change and what the lab then does, in order; nothing changed";
        succeed = ''
          ${shrink} tmaster --dry-run > plan.txt
          grep -c 'kubernetes.enable = false' plan.txt >/dev/null
          grep -c 'nodes: only tmaster (tworker out' plan.txt >/dev/null
          grep -c '1\. tmaster goes through the lab.s last cluster step: k3s stays on, every app runs natively on tmaster, its data handed back from Kubernetes (whoami)' plan.txt >/dev/null
          grep -c '2\. once each one runs there with its data: tworker leave the cluster' plan.txt >/dev/null
          grep -c '3\. then tmaster turns Kubernetes off' plan.txt >/dev/null
          if grep -c 'It would hold' plan.txt >/dev/null; then exit 1; fi
          git diff --quiet
        '';
      }
      {
        desc = "it asks first: without a terminal or --yes, it stops, changing nothing";
        succeed = ''
          if ${shrink} tmaster </dev/null >out.txt 2>&1; then exit 1; fi
          grep -c 'Add --yes' out.txt >/dev/null
          git diff --quiet
        '';
      }
      {
        desc = "--yes: profile = \"single\", Kubernetes off, kubernetes.retire = true, tmaster alone (tworker's entry and hosts/tworker/ gone), committed";
        succeed = ''
          ${shrink} tmaster --yes > out.txt
          [ "$(${eval "kubernetes.enable"})" = false ]
          [ "$(${eval "nodes"} | jq -c 'keys')" = '["tmaster"]' ]
          [ "$(${eval "nodes.tmaster.address"})" = '"192.168.1.10"' ]
          [ "$(${eval "profile"})" = '"single"' ]
          [ "$(${eval "kubernetes.retire"})" = true ]
          [ ! -e hosts/tworker ] && [ -e hosts/tmaster/hardware-configuration.nix ]
          [ "$(git log -1 --format=%s)" = 'lab: shrink to one machine (tmaster)' ]
          git diff --quiet HEAD
        '';
      }
    ];
  };
}
