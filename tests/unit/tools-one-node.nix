# A lab of one machine (nixlab start's first lab) builds nixlab doctor and logs,
# and with it the nixlab command: doctor --report's loop over the nodes,
# with a lone "name|address" in it, was a shellcheck finding (SC2041)
# that failed the build (found on real hardware: `nix flake check` of
# nixlab try's demo lab).
{
  lib,
  pkgs,
  mkTools,
  baseVars,
  soloMaster,
}:

let
  tools = mkTools {
    vars = baseVars // {
      nodes.tmaster = soloMaster "192.168.1.50";
    };
  };
in
{
  tools-one-node = pkgs.runCommand "test-tools-one-node" { } ''
    test -x ${tools.doctor}/bin/nixlab-doctor
    test -x ${tools.nixlab}/bin/nixlab
    touch $out
  '';
}
