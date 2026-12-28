# The lab's own git server (gitServer.*; docs: Without GitHub): this
# repository hosted on one of the lab's nodes, as a bare repository, instead
# of on GitHub. No account anywhere; the repository never leaves your
# network. The first step of GitHub-free mode (the Forgejo option, with a
# web UI, CI runners and Renovate, comes on top of it later).
#
#   options.nix   the settings (nixlab.modules.vars.gitServer): gitServer.*,
#                 gitRepository's default (the read-only address below), the
#                 checks across settings
#   native.nix    the node that hosts it (nixlab.modules.nixos.gitServer):
#                 the `git` user (your SSH key, git commands only), the bare
#                 repository under dir (kept across reboots: /persist), its
#                 hooks (./hooks.nix), the read-only HTTP address
#                 (./git-http.py) for the nodes and Argo CD or Flux, open to
#                 lan.subnet only
#   hooks.nix     what a push to main goes through before it's taken: the
#                 same checks CI runs for a lab on GitHub (the leak guard,
#                 the generated Secrets, the render, every node's
#                 evaluation), niced and with a timeout; then the rendered
#                 manifests committed to renderedBranch
#
# Its backup: with per-app backups (backups.apps), restic of dir into the
# same S3 target (modules/nixos/native/apps/backups.nix); every clone of it
# (yours) is a whole copy too.
{ lib }:

rec {
  topLevelModules = [
    ./options.nix
    ./native.nix
  ];
  # Where the node keeps the repository (the git user's home).
  dir = "/var/lib/nixlab-git";
  # The branch the nodes upgrade from (modules/nixos/base/auto-upgrade:
  # ref=main), the one a push is checked for.
  mainBranch = "main";
  # A lab's settings, in its repository (mkFlake's varsFile default): the
  # hook reads whether a push turns gitServer off.
  varsFile = "vars.nix";
  # What follows from the settings (typed vars, with gitServer.*), for
  # every side that needs it - the settings' own checks, the node, the
  # per-app backups, the tools: { enable; user; name; node (the node's
  # settings, or null); host (its hostname, or null); address; repoDir;
  # readUrl (its read-only address); pushUrl; upstream (gitRepository,
  # or null); repository (what the nodes and the cluster read: readUrl
  # when on, else upstream) }. nodes: the shared library's
  # (lib/cluster/nodes.nix).
  settingsOf =
    nodes: vars:
    let
      cfg = vars.gitServer;
      # (Typed settings leave an unset one out: node null.)
      ref = cfg.node or null;
      node = if ref == null then nodes.firstMaster vars else nodes.byRef vars ref;
      readUrl = "http://${address}:${toString cfg.port}/${cfg.name}.git";
      address =
        if node == null then
          ""
        else if (node.address or null) != null then
          node.address
        else
          node.hostname;
    in
    {
      inherit (cfg) enable user name;
      inherit node address dir;
      host = if node == null then null else node.hostname;
      repoDir = "${dir}/${cfg.name}.git";
      upstream = vars.gitRepository or null;
      repository = if cfg.enable then readUrl else vars.gitRepository or null;
      inherit readUrl;
      pushUrl = "${cfg.user}@${address}:${cfg.name}.git";
    };
}
