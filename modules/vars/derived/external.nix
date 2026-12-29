# Your own cluster (kubernetes.external: its settings and checks are
# modules/k8s/external/options.nix's), as the modules read it. Here, not
# there: the settings-only evaluation (the docs') has no derived values.
{
  lib,
  config,
  nixlab,
  ...
}:

let
  common = import ./common.nix { inherit lib config nixlab; };
  inherit (common) value types;
  ext = config.kubernetes.external;
in
{
  options._nixlab.derived.external = value (types.nullOr types.raw) "kubernetes.external, with its gateways' podNamespace filled in, or null without it: { gitops; gateways.<level> = { name; namespace; sectionName; podNamespace; }; storageClass; sops; namespaceLabels; }.";

  config._nixlab.derived.external =
    if ext.enable then
      {
        inherit (ext)
          gitops
          storageClass
          sops
          namespaceLabels
          ;
        gateways = lib.mapAttrs (_: g: {
          inherit (g) name namespace sectionName;
          podNamespace = if g.podNamespace == null then g.namespace else g.podNamespace;
        }) ext.gateways;
      }
    else
      null;
}
