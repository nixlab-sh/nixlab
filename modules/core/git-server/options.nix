# The lab-hosted repository, as vars.nix sees it (gitServer.*): a module of
# nixlab's top-level evaluation (modules/top-level.nix), contributing these
# settings to nixlab.modules.vars.gitServer, which modules/vars/options.nix
# imports with every other feature's. With gitServer.enable, gitRepository
# defaults to the repository's read-only address on its node, so every
# reader of gitRepository (the nodes' upgrades, Argo CD or Flux, nixlab
# upgrade, nixlab doctor) reads the lab's own copy without a change of its
# own. What follows from the settings (the node, both addresses, the
# directory) is ./default.nix's settingsOf, which the NixOS side
# (./native.nix), the per-app backups (modules/nixos/native/apps) and the
# tools read too.
{
  nixlab.modules.vars.gitServer =
    {
      lib,
      config,
      options,
      nixlab,
      ...
    }:

    let
      inherit (lib) mkOption types literalExpression;
      inherit (nixlab) names;
      cfg = config.gitServer;
      server = (import ./. { inherit lib; }).settingsOf nixlab.nodes config;
      inherit (server) node;
    in
    {
      options.gitServer = mkOption {
        type = types.submodule {
          options = {
            enable = mkOption {
              type = types.bool;
              default = false;
              description = "Host this repository on a node of the lab, instead of GitHub or another git server: a bare repository you push to over SSH (<user>@<its address>:<name>.git; nixlab remote show), checked and rendered on that node before a push is taken (docs: Without GitHub). gitRepository then defaults to its read-only address, which the nodes and Argo CD or Flux read inside your LAN.";
            };
            node = mkOption {
              type = types.nullOr types.str;
              default = null;
              defaultText = literalExpression "the first master (by hostname)";
              example = "master1";
              description = "The node that hosts it, by its key in nodes or its hostname (default: the first master). It needs its fixed address (nodes.<name>.address): the other nodes and the cluster read the repository there.";
            };
            name = mkOption {
              type = types.str;
              default = "lab";
              description = "The repository's name: <name>.git on the node.";
            };
            user = mkOption {
              type = types.str;
              default = "git";
              description = "The user you push as (git@<node>:<name>.git): only git commands, with your SSH key (clusterSshKey).";
            };
            port = mkOption {
              type = types.port;
              default = 9418;
              description = "The port of the read-only HTTP address (gitRepository), open to lan.subnet only.";
            };
            check = mkOption {
              type = types.submodule {
                options.timeoutMinutes = mkOption {
                  type = types.ints.positive;
                  default = 45;
                  description = "How long a push's check (the render and every node's evaluation, at the lowest CPU and disk priority) may take before the push is refused.";
                };
              };
              default = { };
              description = "The check a push to main must pass on the node (docs: Without GitHub).";
            };
          };
        };
        default = { };
        description = "The lab's own git server: this repository hosted on one of its nodes, no account anywhere (docs: Without GitHub).";
      };

      config = lib.mkMerge [
        { gitRepository = lib.mkIf cfg.enable (lib.mkDefault server.readUrl); }
        # (Only in the full vars evaluation, with modules/vars/derived's
        # checks: the settings-only one, for the docs, has no assertions.)
        (lib.optionalAttrs (options ? assertions) {
          assertions = lib.optionals cfg.enable [
            {
              # (No masters yet, a fresh lab: nothing hosts it until one is added.)
              assertion = cfg.node == null || node != null;
              message = "gitServer.node: no node \"${toString cfg.node}\" in nodes (by key or hostname).";
            }
            {
              assertion = node == null || node.address != null;
              message = "gitServer: its node (${toString (node.hostname or "")}) needs its fixed address (nodes.<name>.address): the other nodes and the cluster read the repository there.";
            }
            {
              assertion = names.isUnixName cfg.user && cfg.user != "root" && cfg.user != config.username;
              message = "gitServer.user: \"${cfg.user}\" must be lowercase letters, digits and - (and not root or username).";
            }
            {
              assertion = names.isDnsLabel cfg.name;
              message = "gitServer.name: \"${cfg.name}\" must be lowercase letters, digits and - (like \"lab\").";
            }
            {
              assertion = config.gitRepository == server.readUrl;
              message = "gitServer.enable: gitRepository is \"${config.gitRepository}\", not the lab's own repository (${server.readUrl}). Remove gitRepository from vars.nix (it defaults to that), or turn gitServer off (nixlab remote move-to-lab and move-to-url do both for you).";
            }
          ];
        })
      ];
    };
}
