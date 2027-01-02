# The demo lab `sh nixlab.sh try` copies (demo/), as its own flake builds
# it, at each point of the tour: as it starts, with chapter 1's one line
# (Vaultwarden on), and chapter 3's (Vaultwarden native). Each evaluates
# and its render has every Kubernetes Secret it asks for. v0.45.0's tour
# failed at its very first render (the per-app backups' shared credentials
# missing from demo/), then at chapter 1 (Vaultwarden is VPN-only by
# default, and the demo has no VPN).
{
  lib,
  mkFlake,
  expect,
  is,
}:

let
  demoVars = import ../../demo/vars.nix;
  errorsOf =
    apps:
    (mkFlake {
      src = ../../demo;
      vars = lib.recursiveUpdate demoVars { inherit apps; };
    }).nixidyEnvs.x86_64-linux.homelab.config.nixlab.secrets.errors;
  ok =
    name: apps:
    is (
      errorsOf apps == [ ]
    ) "${name}: every Secret is there: ${lib.concatStringsSep "; " (errorsOf apps)}";
in
{
  demo-renders = expect "demo-renders" [
    (ok "as it starts" { })
    (ok "chapter 1 (one line: Vaultwarden on)" { vaultwarden.enable = true; })
    (ok "chapter 3 (Vaultwarden native)" {
      vaultwarden = {
        enable = true;
        runtime = "native";
      };
    })
  ];
}
