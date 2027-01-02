# The lab-hosted repository, as vars.nix sees it (gitServer.*): a module of
# nixlab's top-level evaluation (modules/top-level.nix), contributing these
# settings to nixlab.modules.vars.gitServer, which modules/vars/options.nix
# imports with every other feature's. One toggle: gitServer.enable, every
# other setting defaulted. What follows from the settings (the node, both
# addresses, which repository the nodes and the cluster read) is
# ./default.nix's settingsOf: _nixlab.derived.gitRepository is its
# `repository` (modules/vars/derived/platform.nix), what every reader
# (the nodes' upgrades, Argo CD or Flux, nixlab upgrade and doctor) reads,
# and the NixOS side (./native.nix), the per-app backups and the tools read
# it too.
{
  nixlab.modules.vars.gitServer =
    {
      lib,
      config,
      options,
      ...
    }:

    let
      # The shared library: the settings evaluation's own `lib`
      # (lib.nixlab: modules/vars/default.nix), not a module argument.
      inherit (lib) nixlab;
      inherit (lib) mkOption types literalExpression;
      inherit (nixlab) names;
      cfg = config.gitServer;
      gs = import ./. { inherit lib; };
      server = gs.settingsOf nixlab config;
      inherit (server) node;
    in
    {
      options.gitServer = mkOption {
        type = types.submodule {
          options = {
            enable = mkOption {
              type = types.bool;
              default = false;
              description = "Host this repository on a node of the lab, in a Forgejo of the lab's own (a core service: not apps.forgejo, which stays yours for anything else), instead of GitHub or another git server: no account anywhere (docs: Without GitHub). Turn it on and push as usual: at that deploy the node copies the repository from gitRepository (its history, branches and tags) into it; every push to main is then checked there by Forgejo Actions (CI's steps, on the node), and the nodes and Argo CD or Flux follow it only once it passed. The next nixlab command offers to point your origin at it. Off again, the same way back.";
            };
            node = mkOption {
              type = types.nullOr types.str;
              default = null;
              defaultText = literalExpression "the first master (by hostname)";
              example = "master1";
              description = "The node that hosts it (its Forgejo and runner), by its key in nodes or its hostname (default: the first master). It needs its fixed address (nodes.<name>.address): the other nodes and the cluster read the repository there.";
            };
            host = mkOption {
              type = types.nullOr types.str;
              default = null;
              defaultText = literalExpression "\"git.<domain>\"";
              description = "Where you reach it (its web UI, and git over HTTPS), through the gateway.";
            };
            port = mkOption {
              type = types.port;
              default = 3030;
              description = "The nodes' and the cluster's way in, on its node: plain HTTP, from lan.subnet only, and read-only (a proxy in front of Forgejo lets through only git's fetches of the lab's repository: no web UI, no API, no push).";
            };
            webPort = mkOption {
              type = types.port;
              default = 3031;
              description = "Its Forgejo itself on its node (the web UI, the API, pushes): the gateway's way in, open to the lab's nodes only (their addresses, nodes.<name>.address), so you reach it through the gateway with its exposure.";
            };
            exposure = mkOption {
              type = types.enum [
                "lan"
                "vpn"
                "public"
              ];
              default = "lan";
              description = "Who reaches it through the gateway, as an app's exposure: \"lan\" (your LAN and the VPN), \"vpn\" (only VPN users) or \"public\".";
            };
            owner = mkOption {
              type = types.str;
              default = "homelab";
              description = "The organization the repository is in (made by itself, owned by its admin, \"nixlab\", for break-glass only: its password is in the node's /var/lib/nixlab-git/admin-password; the lab's users get accounts of their own, docs: Without GitHub).";
            };
            name = mkOption {
              type = types.str;
              default = "lab";
              description = "The repository's name: <owner>/<name>.";
            };
            checkedBranch = mkOption {
              type = types.str;
              default = "checked";
              description = "The branch the check moves to each commit of main that passed it: what the nodes upgrade from.";
            };
            check = mkOption {
              type = types.submodule {
                options = {
                  timeoutMinutes = mkOption {
                    type = types.ints.positive;
                    default = 45;
                    description = "How long a push's check (the render and every node's evaluation) may take before it fails.";
                  };
                  memoryMax = mkOption {
                    type = types.str;
                    default = "3G";
                    description = "The most memory the runner (and so the check) may use on the node (systemd's MemoryMax): beyond it the check fails, the node's apps don't.";
                  };
                };
              };
              default = { };
              description = "The check every push to main goes through on the node (Forgejo Actions, at the lowest CPU and disk priority; docs: Without GitHub).";
            };
            renovate = mkOption {
              type = types.submodule {
                options = {
                  enable = mkOption {
                    type = types.bool;
                    default = true;
                    description = "Run Renovate on the node, against it: the update pull requests GitHub's Renovate would open (nixlab's preset, your renovate.json5: what merges by itself once its check passes and what waits for you stays the same), opened in it and checked by Forgejo Actions like any push. It needs the internet (the updates' sources); a repository without renovate.json5 is left alone. Docs: Without GitHub.";
                  };
                  schedule = mkOption {
                    type = types.str;
                    default = "*-*-* 03:00:00";
                    description = "When it runs (systemd's OnCalendar; a run missed while the node was off happens at its next boot).";
                  };
                  memoryMax = mkOption {
                    type = types.str;
                    default = "2G";
                    description = "The most memory a run may use (systemd's MemoryMax): beyond it the run fails, the node's apps don't.";
                  };
                  timeoutMinutes = mkOption {
                    type = types.ints.positive;
                    default = 60;
                    description = "How long a run may take before it's stopped (the next one carries on).";
                  };
                };
              };
              default = { };
              description = "Renovate against the lab's git server, on its node, at the lowest CPU and disk priority (docs: Without GitHub).";
            };
          };
        };
        default = { };
        description = "The lab's own git server: this repository hosted on one of its nodes, in a Forgejo of its own (not apps.forgejo), no account anywhere (docs: Without GitHub).";
      };

      config = lib.mkMerge [
        # Through the gateway like an app (an external route, at its node).
        {
          routes.${gs.routeName} = lib.mkIf cfg.enable {
            inherit (server) address;
            port = server.webPort;
            host = server.webHost;
            inherit (cfg) exposure;
          };
        }
        # (Only in the full vars evaluation, with modules/vars/derived's
        # checks: the settings-only one, for the docs, has no assertions.)
        (lib.optionalAttrs (options ? assertions) {
          assertions = [
            {
              assertion = cfg.enable || config.gitRepository != null;
              message = "gitRepository: set it to this repository's URL (like \"https://github.com/you/lab.git\"), or keep the repository on the lab itself: gitServer.enable = true (docs: Without GitHub).";
            }
          ]
          ++ lib.optionals cfg.enable [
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
              assertion = lib.all names.isDnsLabel [
                cfg.owner
                cfg.name
                cfg.checkedBranch
              ];
              message = "gitServer: owner, name and checkedBranch must be lowercase letters, digits and - (like \"homelab\", \"lab\", \"checked\").";
            }
            {
              # Renovate's account is no person's (its admin's name is
              # reserved for every app: sso.reservedUsers).
              assertion = !(cfg.renovate.enable && config.users ? ${gs.renovate.account});
              message = "users.${gs.renovate.account}: that's the lab's git server's Renovate account (gitServer.renovate): give the user another name.";
            }
            {
              # Side by side with the catalog's Forgejo, never in its way.
              assertion =
                let
                  f = config.apps.forgejo or null;
                  on = f != null && f.enable;
                  entry = nixlab.catalog.entries.forgejo;
                in
                !on
                || (
                  (if f.host != null then f.host else "forgejo.${config.domain}") != server.webHost
                  && !(lib.elem entry.native.port [
                    cfg.port
                    cfg.webPort
                  ])
                );
              message = "gitServer: its host (${server.webHost}) and ports (${toString cfg.port}, ${toString cfg.webPort}) must differ from apps.forgejo's: set gitServer.host, gitServer.port or gitServer.webPort.";
            }
            {
              assertion = cfg.port != cfg.webPort;
              message = "gitServer: port (the read-only proxy) and webPort (Forgejo itself) must differ.";
            }
          ];
        })
      ];
    };
}
