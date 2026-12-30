# GitOps engine settings nixlab derives. Split from the old
# modules/vars/derived.nix (see default.nix).
{
  lib,
  config,
  ...
}:

let
  # The shared library: the settings evaluation's own `lib`
  # (lib.nixlab: modules/vars/default.nix), not a module argument.
  inherit (lib) nixlab;
  common = import ./common.nix { inherit lib config nixlab; };
  inherit (common)
    str
    bool
    d
    ;
in
{
  options._nixlab.derived = {
    gitopsEngine = str "The GitOps controller: \"argocd\" or \"flux\". Only with layers.gitops, or on your own cluster (kubernetes.external.gitops: yours).";
    argocd = bool "Argo CD deploys the render: nixlab's (layers.gitops), or yours (kubernetes.external).";
    flux = bool "Flux deploys the render: nixlab's (layers.gitops), or yours (kubernetes.external).";
  };

  config._nixlab.derived = {
    gitopsEngine = if d.external != null then d.external.gitops else config.gitops.engine;
    argocd = (d.layers.gitops || d.external != null) && d.gitopsEngine == "argocd";
    flux = (d.layers.gitops || d.external != null) && d.gitopsEngine == "flux";
  };
}
