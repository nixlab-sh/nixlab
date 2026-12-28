# Your own cluster, as vars.nix sees it (kubernetes.external): a module of
# nixlab's top-level evaluation (modules/top-level.nix), contributing to
# nixlab.modules.vars.external, which modules/vars/options.nix imports with
# every other feature's (nixlab.core.top). Its settings join the kubernetes
# section (options.nix's, merged: a submodule declared twice), what nixlab
# derives from them is _nixlab.derived.external, and whatever needs a
# capability only nixlab's own cluster has (capabilities.nix) is refused,
# each naming its setting and the fix.
{
  nixlab.modules.vars.external =
    {
      lib,
      config,
      options,
      nixlab,
      ...
    }:

    let
      inherit (lib) mkOption types;
      inherit (nixlab.core.external) capabilities;
      ext = config.kubernetes.external;
      d = config._nixlab.derived;
      # The levels a route is served at (exposure "public", "lan"), each
      # through one of your gateways.
      routedLevels = lib.filter d.exposure.routed d.exposure.levels;
      gatewayRef = types.submodule {
        options = {
          name = mkOption {
            type = types.str;
            example = "internal";
            description = "The Gateway's name.";
          };
          namespace = mkOption {
            type = types.str;
            example = "gateways";
            description = "The Gateway's namespace.";
          };
          sectionName = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "https";
            description = "The Gateway's listener the routes attach to (null: any listener that takes them).";
          };
          podNamespace = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Where the gateway's own pods run, which each app's NetworkPolicies let in (networkPolicies.enable). Null: the Gateway's namespace.";
          };
        };
      };
      # What needs a capability only nixlab's own cluster has, by name.
      refused = lib.concatLists (
        lib.mapAttrsToList (
          _: c:
          map
            (u: {
              assertion = false;
              message = "${u.setting}: needs ${c.title} (${c.what}), which only nixlab's own cluster has, and the apps run on yours (kubernetes.external.enable): ${u.fix}";
            })
            (
              c.uses {
                settings = config;
                inherit (nixlab) core;
              }
            )
        ) (lib.filterAttrs (_: c: c.own) capabilities)
      );
    in
    {
      # (No default or description: options.nix declares the section.)
      options.kubernetes = mkOption {
        type = types.submodule {
          options.external = mkOption {
            type = types.submodule {
              options = {
                enable = mkOption {
                  type = types.bool;
                  default = false;
                  description = "nixlab's apps on a Kubernetes cluster that's yours: nixlab renders them (nixlab render, and CI to the rendered branch) for your Argo CD or Flux, and installs nothing else - no k3s, no machines (nodes stays empty), none of its own core. What needs nixlab's own cluster is refused (docs: Running nixlab's apps on your own cluster).";
                };
                gitops = mkOption {
                  # k8s/backends/gitops's engines.
                  type = types.enum (lib.attrNames nixlab.core.gitops.engines);
                  # The core tier's engine (gitops.engine's default too).
                  default = lib.head (
                    lib.attrNames (lib.filterAttrs (_: e: e.tier == "core") nixlab.core.gitops.engines)
                  );
                  description = "Your GitOps controller, which syncs the rendered branch: \"argocd\" (apply apps/, the app-of-apps, once) or \"flux\" (apply flux-apps/ once).";
                };
                gateways = mkOption {
                  type = types.attrsOf gatewayRef;
                  default = { };
                  example = lib.literalExpression ''
                    {
                      lan = { name = "internal"; namespace = "gateways"; };
                      public = { name = "public"; namespace = "gateways"; sectionName = "https"; };
                    }
                  '';
                  description = "Your Gateway API gateways, by exposure level (\"lan\", \"public\"): an app's route attaches to the one for its level. A level without one is refused for every app that has it.";
                };
                storageClass = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  example = "longhorn";
                  description = "The storage class every volume is on (kubectl get storageclass). Needed.";
                };
                sops = mkOption {
                  type = types.bool;
                  default = false;
                  description = "Your GitOps controller decrypts SOPS-encrypted Secrets, so apps with Secrets can run: Flux with a Secret sops-age in flux-system holding your age key; Argo CD with KSOPS as a config management plugin named ksops (nixlab's own Argo CD has both).";
                };
                namespaceLabels = mkOption {
                  type = types.attrsOf types.str;
                  default = { };
                  example = {
                    "example.org/team" = "homelab";
                  };
                  description = "Labels on every namespace the apps get (your cluster's own conventions).";
                };
              };
            };
            default = { };
            description = "nixlab's apps on your own Kubernetes cluster.";
          };
        };
      };

      options._nixlab.derived.external = mkOption {
        type = types.nullOr types.raw;
        readOnly = true;
        internal = true;
        description = "kubernetes.external, with its gateways' podNamespace filled in, or null without it: { gitops; gateways.<level> = { name; namespace; sectionName; podNamespace; }; storageClass; sops; namespaceLabels; }.";
      };

      config = {
        _nixlab.derived.external =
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

        # (Not in the settings-only evaluation, for the docs: it has no
        # checks.)
      }
      // lib.optionalAttrs (options ? assertions) {
        assertions = lib.optionals ext.enable (
          [
            {
              assertion = config.kubernetes.enable;
              message = "kubernetes.external.enable: the apps run on your Kubernetes cluster, so kubernetes.enable stays true";
            }
            {
              assertion = ext.storageClass != null;
              message = "kubernetes.external.storageClass: name the storage class your cluster's volumes are on (kubectl get storageclass lists them)";
            }
          ]
          ++ map (level: {
            assertion = false;
            message = "kubernetes.external.gateways.${level}: there's no exposure level \"${level}\" served through a gateway: use ${lib.concatStringsSep " or " routedLevels}";
          }) (lib.subtractLists routedLevels (lib.attrNames ext.gateways))
          ++ refused
        );
      };
    };
}
