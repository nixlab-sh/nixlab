# The demo lab `sh nixlab.sh try` copies (demo/), as its own flake builds
# it: its render has every Kubernetes Secret it asks for. v0.45.0's tour
# failed at its very first render, the per-app backups' shared credentials
# (secrets/k8s/_shared/backup-credentials.yaml) missing from demo/.
{
  lib,
  mkFlake,
  expect,
  is,
}:

let
  env = (mkFlake { src = ../../demo; }).nixidyEnvs.x86_64-linux.homelab;
  failed = map (a: a.message) (lib.filter (a: !a.assertion) env.config.nixidy.assertions);
in
{
  demo-renders = expect "demo-renders" [
    (is (failed == [ ]) "the demo's render has no failed assertion: ${lib.concatStringsSep "\n" failed}")
  ];
}
