# What an app on a host asks for that a host doesn't have
# (./capabilities.nix), each naming the app: modules/k8s/native-apps.nix
# adds them to nixlab.nativeAppErrors (the render and every machine refuse
# to build while there's one).
{ lib }:

let
  capabilities = import ./capabilities.nix { inherit lib; };
in
{
  # The native apps (nixlab.nativeApps' values) whose node is a host.
  errorsOf =
    apps:
    lib.concatMap (
      a:
      let
        refuse = c: "nixlab.app ${a.name}: runs on host ${a.node}: ${c.title}: ${c.what}: ${c.fix}";
      in
      lib.optional (a.nixos == null) (refuse capabilities.podmanApps)
      ++ lib.optional (a.secretEnv != { } || a.secretFiles != { }) (refuse capabilities.secrets)
      ++ lib.optional (a.stateOn == "nas") (refuse capabilities.nas)
    ) apps;
}
