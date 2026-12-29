# nixlab's GitOps engines (vars.nix gitops.engine). Each one provides the same
# interface, so the rest of nixlab asks the selected engine instead of
# checking which one it is:
#   name             what it's called in messages
#   tier             "core" (gitops.engine's default; exactly one) or
#                    "standard" (docs/catalog-entries.md, "Catalog
#                    tiers"). New engines default to "standard"
#   module           its controller's file (<engine>/app.nix: a top-level
#                    module contributing to nixlab.modules.nixidy.gitops,
#                    self-gated)
#   protect          obj -> annotations keeping the controller from deleting
#                    it (PVCs, CRDs, namespaces)
#   bootstrap        { pkgs, nixidyEnv, k8sVars } -> { name; description; path; script; }:
#                    the master's one-time install on a fresh cluster
#   uninstall        { pkgs } -> { path; script; }: removing it from a running
#                    cluster, leaving what it deployed (switching engines, or
#                    GitOps off); a no-op where it isn't installed
#   cli              pkgs -> packages for the master
#   monitoring       { serviceMonitor, scrapeService, namespace } ->
#                    { objects; scrapeConfigs; kubeStateMetrics; }
#   alertPrefix      its alerts' names start with it (core/monitoring/rules.nix)
#   sopsKey          { namespace; entry; }: where the master puts the age key
#                    (Secret sops-age) for it to decrypt Secrets with
#   secretsFiles     { app, objectFiles, encryptedFiles } -> extra files the
#                    Secrets' directory needs for it to decrypt them
# A test checks every engine provides all of it.
{ lib }:

rec {
  # Every engine is a folder here (<engine>/default.nix), the same pattern
  # as core/dns/'s providers/: no hand list to keep in sync with this
  # directory, and gitops.engine's enum (gitops/options.nix) is derived
  # from these same keys.
  engines = lib.genAttrs (lib.attrNames (
    lib.filterAttrs (_: type: type == "directory") (builtins.readDir ./.)
  )) (e: import (./. + "/${e}") { inherit lib; });
  # The whole GitOps aspect as modules of nixlab's top-level evaluation
  # (modules/top-level.nix; docs/architecture-direction.md, step F): its
  # settings (options.nix: nixlab.modules.vars.gitops) and every engine's
  # own nixidy module (<engine>/app.nix, self-gated on vars.gitopsEngine:
  # nixlab.modules.nixidy.gitops), engines/'s own lexical order. Nothing
  # else imports these files: nixidy.nix and modules/vars/options.nix each
  # import their class's collected modules, whichever features they come
  # from. No NixOS modules: every engine is Kubernetes only.
  topLevelModules = [
    ./options.nix
  ]
  ++ lib.concatMap (
    e: lib.optional (builtins.pathExists (./. + "/${e}/app.nix")) (./. + "/${e}/app.nix")
  ) (lib.attrNames engines);
  interface = [
    "name"
    "tier"
    "module"
    "protect"
    "bootstrap"
    "uninstall"
    "cli"
    "monitoring"
    "alertPrefix"
    "sopsKey"
    "secretsFiles"
  ];

  # Prose for docs generated from this interface later
  # (tests/unit/docs-fields.nix checks it has both).
  docs = {
    summary = "The GitOps engine deploying everything: Argo CD (a web UI), Flux (lighter), or none.";
    switch = {
      kind = "live";
      how = "change gitops.engine (or turn GitOps off) and deploy: the master removes the engine no longer in use, keeping everything it deployed, and the new one takes over as it is (docs/choices.md, GitOps: Argo CD, Flux, or none).";
      test = "vm-gitops-switch";
    };
  };

  # The engine deploying the render, or null without GitOps: nixlab's own
  # (layers.gitops), or yours on your own cluster (kubernetes.external).
  selected = vars: if vars.argocd || vars.flux then engines.${vars.gitopsEngine} else null;
}
