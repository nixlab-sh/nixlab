# A lab without the VPN (vpn.enable = false: nixlab start's "simple" lab,
# for one) builds add-wg-user, and with it the nixlab command: its refusal
# ("the VPN is off") left the rest of the tool unreachable, which
# shellcheck fails the build on (found on real hardware: `nix flake check`
# of nixlab try's demo lab).
{
  lib,
  pkgs,
  mkTools,
  baseVars,
}:

let
  tools = mkTools { vars = lib.recursiveUpdate baseVars { vpn.enable = false; }; };
in
{
  tools-vpn-off = pkgs.runCommand "test-tools-vpn-off" { } ''
    test -x ${tools.add-wg-user}/bin/nixlab-add-wg-user
    test -x ${tools.nixlab}/bin/nixlab
    touch $out
  '';
}
