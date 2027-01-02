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
#                 and Argo CD or Flux: its plain HTTP port (gitServer.port),
#                 from lan.subnet, a proxy that lets through only git's
#                 fetches of the lab's repository; Forgejo itself
#                 (gitServer.webPort) open to the lab's nodes only, for the
#                 gateway
#   check.nix     that check: CI's steps for a lab (template/.github/
#                 workflows: the leak guard, the generated Secrets, every
#                 node's configuration, the render); on success the
#                 Secrets committed, the render committed to renderedBranch,
#                 and the commit put on candidateBranch, which native.nix's
#                 nixlab-git-sign signs onto checkedBranch (a signed commit
#                 with its tree): what the nodes upgrade from, once they've
#                 checked its signature (verified.nix). A failing commit
#                 never moves either.
#   verified.nix  that signature, as the nodes and hosts check it before
#                 they build
#   workflow.nix  the workflow that runs it (.forgejo/workflows/), kept in
#                 the repository by native.nix
#   render.nix    what it asks of the rest of the lab (nixlab.modules.nixidy
#                 .gitServer): its generated Secrets (each user's first
#                 password, Renovate's account's) and, with single sign-on,
#                 its OIDC client
#
# The lab's people (users.<name>, docs/people.md) get an account each in
# it, through their contract (lib/catalog/users.nix sync, userSteps below:
# made once, an admin's a Forgejo admin, a user no longer declared
# disabled, never deleted), each with a first password generated into the
# Secret nixlab-git-user-<name>; with single sign-on, they sign in through
# the lab's provider too. Renovate (renovate below) runs on its node on a
# timer, against it, as an account of its own.
#
# Its backup: with per-app backups (backups.apps), restic of dir into its
# own repository in the same S3 target (modules/nixos/native/apps).
{ lib }:

rec {
  topLevelModules = [
    ./options.nix
    ./native.nix
    ./render.nix
  ];
  # Its Forgejo's own: the system user, the state directory (its
  # database, repositories, generated secrets, admin password, API token;
  # not the app's /var/lib/forgejo), the gateway route's name (and so its
  # namespace on Kubernetes) and its restic repository.
  user = "nixlab-git";
  dir = "/var/lib/nixlab-git";
  # What the nodes build from it, verified first (./verified.nix).
  verified = import ./verified.nix { inherit lib; };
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
  # Its own admin, never a person's: made first, its password generated on
  # the node (dir/admin-password), for break-glass only.
  adminName = "nixlab";

  # --- The lab's people -----------------------------------------------------
  # Its Secrets, as a catalog app's are named (<app>-<secret> in the
  # namespace <app>: lib/catalog/catalog.nix secrets), the app being
  # routeName: each user's first password (users.nix secretOf: the Secret
  # nixlab-git-user-<name>, key password, the value
  # nixlab_git_user_<name>_password) and Renovate's account's.
  app = routeName;
  # Who it made accounts for (users.nix sync's state), with its data.
  usersState = "${dir}/.nixlab-users";
  # Each person's account, as the users' contract runs it (users.nix sync:
  # $name, $email, $admin, $passwordFile; disable: $name only), in a shell
  # with `call` (Forgejo's API as its admin) and the API's address in $api.
  # Made once, with the first password (never touched again: theirs to
  # change); on again and admin or not at every sync; off (prohibit_login)
  # once they're no longer declared, never deleted (their repositories
  # stay).
  userSteps = {
    create = ''
      if ! call "$api/users/$name" >/dev/null; then
        nixlab-git-forgejo admin user create --username "$name" --email "$email" \
          --password "$(cat "$passwordFile")" --must-change-password=false
        echo "nixlab-git users: made $name's account"
      fi
    '';
    enable = ''
      jq -n --arg n "$name" --argjson a "$admin" '{login_name: $n, source_id: 0, admin: $a, prohibit_login: false}' \
        | call -X PATCH -d @- "$api/admin/users/$name" >/dev/null
    '';
    disable = ''
      if call "$api/users/$name" >/dev/null; then
        jq -n --arg n "$name" '{login_name: $n, source_id: 0, admin: false, prohibit_login: true}' \
          | call -X PATCH -d @- "$api/admin/users/$name" >/dev/null
        echo "nixlab-git users: $name isn't a user any more: their account is disabled (not deleted)"
      fi
    '';
  };
  # Single sign-on's login source in it (its name, in the callback path the
  # provider sends the browser back to).
  ssoSource = "sso";
  ssoRedirectPath = "/user/oauth2/${ssoSource}/callback";
  # Whether it signs in through the lab's provider: as for a catalog app
  # running natively (modules/apps/catalog.nix nativeSsoOk), sso.enable and
  # a provider that runs natively too, without Kubernetes.
  ssoOn =
    nixlab: derived:
    derived.features.sso
    && !derived.kube
    && nixlab.core.sso.providers.${derived.ssoProvider}.capabilities.native;

  # Its generated Secrets, by secret, as a catalog entry's `secrets` (keys
  # with `generate`): each user's first password, and Renovate's.
  secretsOf =
    nixlab: vars:
    nixlab.catalog.users.secretsOf (vars.users or { })
    // lib.optionalAttrs vars.gitServer.renovate.enable {
      ${renovate.secret}.${nixlab.catalog.users.secretKey}.generate = 24;
    };

  # --- Renovate -------------------------------------------------------------
  # Its account (not a person's: no user may take its name) and its unit.
  # Its password is generated into the Secret nixlab-git-renovate (key
  # password); each run makes a token from it, and drops the last one.
  renovate = {
    account = "renovate";
    secret = "renovate";
    unit = "nixlab-git-renovate";
    # Its branches (Renovate's own default prefix, given to it so the
    # workflow's trigger can't drift from it): the workflow checks them
    # like main, and first writes what follows from their pins (nix run
    # .#fix), as renovate-fix.yml does on GitHub.
    branchPrefix = "renovate/";
    # What its token may do: what Renovate needs on Forgejo.
    scopes = [
      "write:repository"
      "write:issue"
      "read:user"
      "read:organization"
    ];
  };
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
      inherit (cfg) port webPort;
      webHost = if (cfg.host or null) != null then cfg.host else "git.${vars.domain}";
      path = "${cfg.owner}/${cfg.name}.git";
      readUrl = "http://${address}:${toString port}/${path}";
    in
    {
      inherit (cfg) enable owner name;
      # Where the check puts a commit that passed; nixlab-git-sign
      # (./native.nix) signs it onto checkedBranch.
      candidateBranch = "${cfg.checkedBranch}-candidate";
      inherit
        node
        address
        port
        webPort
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
