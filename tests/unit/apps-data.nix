# The tools that read the apps (nixlab import, logs, backup, ...: their data
# from lib/build/apps-data.nix), as a lab's flake builds them, with a
# catalog app on Kubernetes that has a NixOS form (Uptime Kuma): they
# evaluate. The lab's catalog didn't pass on nativePathsOf, which that
# app's native directories come from, so `nix flake check` (and those
# tools) failed with "attribute 'nativePathsOf' missing" (found on real
# hardware, in nixlab try's chapter 5).
{
  lib,
  mkFlake,
  baseVars,
  testSecrets,
  expect,
  is,
}:

let
  flake = mkFlake {
    src = ../../template;
    vars = lib.recursiveUpdate baseVars { apps.uptime-kuma.enable = true; };
    secretsFile = testSecrets;
    allowUnencryptedSecrets = true;
    hardwareConfig = _: ../../template/hosts/example/hardware-configuration.nix;
  };
in
{
  apps-data-tools = expect "apps-data-tools" [
    (is (lib.hasSuffix "/bin/nixlab-import" flake.apps.x86_64-linux.import.program) "nixlab import evaluates")
    (is (lib.hasSuffix "/bin/nixlab-logs" flake.apps.x86_64-linux.logs.program) "nixlab logs evaluates")
  ];
}
