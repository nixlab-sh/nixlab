# The lab's own git server (gitServer.*; docs: Without GitHub): this
# repository hosted on one of the lab's nodes, in a Forgejo of the lab's
# own, instead of on GitHub. A core service (like the gateway or DNS), not
# the catalog's Forgejo (apps.forgejo, your general-purpose git hosting):
# its own user, state directory, database, port, host, admin, runner and
# backup, sharing only the Forgejo package, so either can run without the
# other, or both side by side. One toggle, gitServer.enable; no account
# anywhere, the repository never leaves your network.
#
#   options.nix   the settings (nixlab.modules.vars.gitServer): the toggle
#                 and its defaults, its route through the gateway (an
#                 external route: routes.<routeName>), the checks across
#                 settings (none of it colliding with apps.forgejo)
#   native.nix    the node (nixlab.modules.nixos.gitServer): Forgejo (its
#                 own unit, not services.forgejo: that one is the app's),
#                 its admin and the lab's repository made by itself at the
#                 deploy that turns it on (copied from gitRepository, every
#                 branch and tag; empty without one), Forgejo Actions and a
#                 runner (forgejo-runner, host mode, with Nix) running
#                 ./check.nix on every push to main: niced, idle I/O, a
#                 memory limit and a timeout. The read side for the nodes
#                 and Argo CD or Flux: its plain HTTP port, from lan.subnet
#   check.nix     that check: CI's steps for a lab (template/.github/
#                 workflows: the leak guard, the generated Secrets, every
#                 node's configuration, the render); on success the
#                 Secrets committed, the render committed to renderedBranch,
#                 and checkedBranch moved to the commit: what the nodes
#                 upgrade from. A failing commit never moves either.
#   workflow.nix  the workflow that runs it (.forgejo/workflows/), kept in
#                 the repository by native.nix
#
# Its backup: with per-app backups (backups.apps), restic of dir into its
# own repository in the same S3 target (modules/nixos/native/apps).
_:

rec {
  topLevelModules = [
    ./options.nix
    ./native.nix
  ];
  # Its Forgejo's own: the system user, the state directory (its
  # database, repositories, generated secrets, admin password, API token;
  # not the app's /var/lib/forgejo), the gateway route's name (and so its
  # namespace on Kubernetes) and its restic repository.
  user = "nixlab-git";
  dir = "/var/lib/nixlab-git";
  routeName = "nixlab-git";
  backupRepo = "nixlab-git";
  # The branch you push to, the one the check runs for (and the nodes
  # upgrade from without gitServer).
  mainBranch = "main";
  # A lab's settings, in its repository (mkFlake's varsFile default): the
  # check reads whether a push turns gitServer off.
  varsFile = "vars.nix";
  # The runner's label (workflow.nix's runs-on) and instance name.
  runnerLabel = "nixlab-git";
  # What follows from the settings (typed vars, with gitServer.*), for
  # every side that needs it - the settings' own checks, the node, the
  # tools: { enable; node (the node's settings, or null); host (its
  # hostname, or null); address; port; webHost (its host: gitServer.host,
  # else git.<domain>); owner; name; readUrl (what the nodes and the
  # cluster read: its plain HTTP port, LAN only); pushUrl (yours: through
  # the gateway, https://<webHost>/...);
  # upstream (gitRepository, or null); repository (what the nodes and the
  # cluster read: readUrl when on, else upstream); branch (what the nodes
  # upgrade from: checkedBranch when on, else main) }. nixlab: the shared
  # library (its nodes).
  settingsOf =
    nixlab: vars:
    let
      cfg = vars.gitServer;
      inherit (nixlab) nodes;
      # (Typed settings leave an unset one out: node null.)
      ref = cfg.node or null;
      node = if ref == null then nodes.firstMaster vars else nodes.byRef vars ref;
      address =
        if node == null then
          ""
        else if (node.address or null) != null then
          node.address
        else
          node.hostname;
      inherit (cfg) port;
      webHost = if (cfg.host or null) != null then cfg.host else "git.${vars.domain}";
      path = "${cfg.owner}/${cfg.name}.git";
      readUrl = "http://${address}:${toString port}/${path}";
    in
    {
      inherit (cfg) enable owner name;
      inherit
        node
        address
        port
        readUrl
        webHost
        ;
      host = if node == null then null else node.hostname;
      pushUrl = "https://${webHost}/${path}";
      upstream = vars.gitRepository or null;
      repository = if cfg.enable then readUrl else vars.gitRepository or null;
      branch = if cfg.enable then cfg.checkedBranch else mainBranch;
    };
}
