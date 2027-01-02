# nixlab deploy-host's plan (--dry-run: nothing connects): Nix's installer
# for a host without Nix is the release pinned for the host's platform
# (pins/default.nix releases.nix-installer-<system>, its file's SHA-256
# from pins/lock.json), checked before it runs; never an unpinned
# nix-latest script piped to sh.
{
  lib,
  pkgs,
  testLib,
  mkTools,
  templateVars,
}:

let
  pins = (import ../../lib/pins.nix { inherit lib; }).nixlab.releases;
  x86 = pins.nix-installer-x86_64-linux;
  hex = builtins.convertHash {
    inherit (x86) hash;
    toHashFormat = "base16";
  };
  tools = mkTools {
    vars = templateVars // {
      hosts.ubox = {
        hostname = "ubox";
        address = "192.168.1.30";
        # (The tools get vars.nix as written, not typed: the options'
        # defaults spelled out.)
        user = null;
        system = "x86_64-linux";
      };
    };
  };
in
{
  tool-deploy-host = testLib.mkSandboxTest {
    name = "deploy-host";
    runtimeInputs = [ tools.deploy-host ];
    setup = ''
      mkdir repo && cd repo && touch flake.nix vars.nix
    '';
    steps = [
      {
        desc = "the pinned installer for the host's platform, by its version and hash";
        succeed = "nixlab-deploy-host ubox --dry-run | grep -cF ${lib.escapeShellArg "${x86.url} ${hex}"} >/dev/null";
      }
      {
        desc = "never nix-latest";
        succeed = "! nixlab-deploy-host ubox --dry-run | grep -q nix-latest";
      }
    ];
  };
}
