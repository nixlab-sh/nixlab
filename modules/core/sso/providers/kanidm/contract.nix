# Kanidm (sso.provider = "kanidm"): the lab's people (users.<name>, `users`
# below) as Authelia's, each with a generated password
# (recovered into Kanidm with its own `kanidmd recover-account`, never a
# value Kanidm is asked to accept over its API - verified against its
# docs, below) and an optional passkey (WebAuthn) or TOTP of their own,
# registered from its own self-service portal. Standalone (not the VPN
# pod's own, Dex's niche): its own Deployment (kubernetes.nix) or nixpkgs'
# services.kanidm on its node (native.nix) - capabilities.native: true.
#
# Verified against Kanidm's docs (kanidm.github.io/kanidm) and nixpkgs'
# services.kanidm module: WebAuthn/FIDO2 passkeys and TOTP (both its own,
# like Authelia's), PKCE required for every public client (never
# disabled: kanidm.github.io/kanidm/stable/integrations/oauth2.html), a
# consent prompt by default (every client here is first-party, so every
# provider skips it: core/sso/default.nix clientsAreFirstParty - disabled
# the same way Dex's and Authelia's are, kubernetes.nix/native.nix), a
# self-service WebUI but no admin one (its README: "a WebUI for user
# self-service", administration is its CLI/API, unlike Dex's and
# Authelia's files - the same capabilities.adminUi: false). Kanidm never
# accepts an admin-supplied secret: no CLI or API sets a person's password
# or an OAuth2 client's own (only `show-basic-secret` reads the one it
# generated itself), so every client here is public (PKCE, no secret) -
# nixlab's own clients may ask for a generated one (sso.clients isn't
# told which provider is selected), but Kanidm never reads it back
# (docs/sso.md, Limits).
{ lib }:

let
  # Its own service, defined once (modules/vars/derived/platform.nix
  # namespaces, like Authelia's): its name and namespace, and the port its
  # own HTTPS listener answers on (kubernetes.nix's container, native.nix's
  # server.settings.bindaddress) - Kanidm refuses plain HTTP, unlike Dex's
  # and Authelia's backends, so both runtimes give it a certificate of its
  # own (kubernetes.nix: cert-manager's; native.nix: a self-generated one,
  # like the lab's own CA) instead of the gateway's terminating it for them.
  service = derived: {
    name = "kanidm";
    namespace = derived.namespaces.kanidm;
    port = 8443;
  };
in
{
  title = "Kanidm";
  # For the website's Apps page and docs/catalog.md's "Built in" table
  # (lib/build/catalog-site.nix).
  description = "Your own generated password, plus a passkey or TOTP as a credential of its own (not only a second factor), on Kubernetes or natively.";
  homepage = "https://kanidm.com/";
  # homarr-labs/dashboard-icons' svg/kanidm.svg (pins/default.nix icons).
  icon = "kanidm";
  # standard (docs/catalog-entries.md, "Core provider tiers"): Authelia's
  # the default (sso.provider's "core", exactly one).
  tier = "standard";
  inherit service;
  capabilities = {
    native = true;
    mfa = true;
    passkeys = true;
    adminUi = false;
  };
  # https://<host>/oauth2/openid/<client_id>: Kanidm's own issuer is per
  # client, unlike Dex's and Authelia's single one (kanidm.github.io/kanidm/
  # stable/integrations/oauth2.html). modules/vars/derived/features.nix's
  # sso.issuer calls this, by the selected provider, with the client's id.
  issuer = derived: clientId: "https://${derived.sso.host}/oauth2/openid/${clientId}";
  # No forward-auth endpoint of its own (unlike Authelia's): apps.<name>.auth
  # keeps the generic oauth2-proxy, a client of Kanidm, the same as Dex's.
  forwardAuth = _: _: null;
  # The lab's people (users.<name>: lib/catalog/users.nix, core/sso's
  # `users`): every one a person, made through its API (usersStep below,
  # native.nix's kanidm-provision and kubernetes.nix's own), with their
  # name and email, in their groups (an admin's with the admins group),
  # and a password generated for them; an optional second factor of their
  # own. Each is in its marker group (usersStep's), so a person nixlab made
  # for a user no longer declared is found again and expired - its own
  # account validity, never a delete.
  users = {
    provisions = true;
    how = "a person each, through its API";
    carries = [
      "displayName"
      "email"
      "groups"
      "admin"
    ];
    removed = "their person expires (Kanidm's account validity): their login is refused, nothing is deleted, and declared again they're valid again";
  };
  # The persons, groups and validity of the lab's users, with `cli` (the
  # `kanidm` command, logged in as idm_admin): the same shell on both
  # runtimes, needing only the CLI and a POSIX shell (Kubernetes' kanidm-
  # tools image has no jq). users: derived.sso.users. A person is made if
  # missing (`person get` answers "No matching entries", exit 0, for
  # one that isn't there: its own CLI's only way to tell), then given its
  # name, email and validity; a group is made if missing (create, its
  # refusal of one that exists ignored) and given exactly
  # its declared members (only groups some user names: one nobody names
  # any more keeps its members). Then every member of the marker group no
  # longer declared expires: never deleted.
  usersStep =
    { cli, users }:
    let
      q = lib.escapeShellArg;
      marker = "nixlab_users";
      groups = lib.unique (lib.concatMap (u: u.groups) (lib.attrValues users));
      membersOf = g: lib.attrNames (lib.filterAttrs (_: u: lib.elem g u.groups) users);
      declared = lib.attrNames users;
    in
    ''
      # Made if missing (`group get` has no "No matching entries" to tell
      # by, unlike `person get`): one that exists already refuses, which
      # is all this needs; the steps after it fail loud if it's still
      # missing.
      ${cli} group create ${marker} 2>/dev/null || true
      ${lib.concatStrings (
        lib.mapAttrsToList (id: u: ''
          if ${cli} person get ${q id} --output json 2>&1 | grep -q 'No matching entries'; then
            ${cli} person create ${q id} ${q u.displayName}
          fi
          ${cli} person update ${q id} --displayname ${q u.displayName} --mail ${q u.email}
          ${cli} person validity expire-at ${q id} never
          ${cli} group add-members ${marker} ${q id}
        '') users
      )}
      ${lib.concatMapStrings (g: ''
        ${cli} group create ${q g} 2>/dev/null || true
        ${cli} group set-members ${q g} ${lib.escapeShellArgs (membersOf g)}
      '') groups}
      # Persons made for users no longer declared: expired, never deleted.
      for spn in $(${cli} group list-members ${marker} --output json | tr -d '[]" ' | tr ',' ' '); do
        id=''${spn%%@*}
        case " ${lib.concatStringsSep " " declared} " in
          *" $id "*) ;;
          *) ${cli} person validity expire-at "$id" now ;;
        esac
      done
    '';
  # Not the VPN pod's own: a standalone deployment, picked up generically
  # (core/sso/default.nix topLevelModules) instead of every provider's
  # name.
  standalone = true;
  # Its Kubernetes deployment, unapplied (a module of the top-level
  # evaluation, nixlab.modules.nixidy.sso, self-gated: kubernetes.nix).
  kubernetesModule = import ./kubernetes.nix;
  # Its native deployment, unapplied (a module of the top-level
  # evaluation, nixlab.modules.nixos.sso, self-gated: native.nix) -
  # capabilities.native: true, unlike Dex's.
  nativeModule = import ./native.nix;
  # sso.enable needs none of these (modules/vars/derived/assertions.nix):
  # like Authelia's, its users are data and its TLS is its own (cert-
  # manager's on Kubernetes, self-generated natively), never a hard
  # requirement.
  requires = _: [ ];
  # kanidm-provision.service (native.nix): the generic native oauth2-proxy
  # (modules/core/gateway/caddy, Kanidm has no forward-auth of its own)
  # waits on it before its first start - its own OIDC client (apps.<name>.
  # auth's login) doesn't exist at Kanidm's per-client issuer
  # (/oauth2/openid/<client_id>) until this unit provisions it, and
  # discovery there 404s until it does.
  nativeProvisioningUnit = _: "kanidm-provision.service";
}
