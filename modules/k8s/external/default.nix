# nixlab's apps on a Kubernetes cluster that's yours (vars.nix
# kubernetes.external): nixlab renders the catalog's apps and your own
# (the same render CI pushes to the rendered branch) for your Argo CD or
# Flux to sync, their routes on your Gateway API gateways, their volumes
# on your storage class - and installs nothing else: no k3s, no machines,
# none of its core (docs/running-apps-on-your-cluster.md).
#
# What works where is data (capabilities.nix): what any conformant cluster
# gives nixlab's apps once a setting names it, and what only nixlab's own
# cluster has. Something that needs the latter is refused, naming it.
#
# As modules of nixlab's top-level evaluation (modules/top-level.nix;
# docs/architecture-direction.md, step F): its settings, what nixlab
# derives from them and the refusals (options.nix:
# nixlab.modules.vars.external), and what the render does differently
# (render.nix: nixlab.modules.nixidy.external).
{ lib }:

{
  capabilities = import ./capabilities.nix { inherit lib; };
  topLevelModules = [
    ./options.nix
    ./render.nix
  ];
}
