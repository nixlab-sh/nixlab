# Authelia (sso.provider = "authelia"), on each runtime (over
# kubernetes.nix's and native.nix's fields): a real identity provider, not
# Dex's zero-click VPN vouching. The lab's people (users.<name>, `users`
# below) sign in with a password of their own (generated, sops) and a
# second factor of their own (TOTP or WebAuthn/passkeys): capabilities,
# below, say so as data instead of nixlab asking whether a provider "is
# Authelia". No admin UI (its configuration is files, like Dex's), standalone
# (not the VPN pod's own, unlike Dex): its own Deployment at auth.<domain>
# (kubernetes.nix), or nixpkgs' services.authelia on its node (native.nix).
# Verified against Authelia v4.39's docs (authelia.com): WebAuthn security
# keys and passwordless passkeys (passkeys, since v4.39), TOTP (mfa), no
# built-in admin UI (configuration is files, per its docs), and nixpkgs'
# services.authelia.instances (native).
{ lib }:

let
  # Authelia's own service, defined once: its name and namespace (from the
  # shared registry, modules/vars/derived/platform.nix namespaces, like
  # every other platform service's - not a literal here), the port it
  # listens on itself (kubernetes.nix's server.address and nixlab.webApp's
  # container port; native.nix's server.address) and its forward-auth
  # endpoint's path (authelia.com/configuration/miscellaneous/
  # server-endpoints-authz). forwardAuth below, kubernetes.nix and
  # native.nix all call `service` (this file) instead of each typing
  # "authelia", 9091 or the path again.
  service = derived: {
    name = "authelia";
    namespace = derived.namespaces.authelia;
    port = 9091;
    forwardAuthPath = "/api/authz/forward-auth";
  };
in
{
  title = "Authelia";
  # For the website's Apps page and docs/catalog.md's "Built in" table
  # (lib/build/catalog-site.nix).
  description = "Your own password and a second factor (TOTP or passkeys) for single sign-on, on Kubernetes or natively.";
  homepage = "https://www.authelia.com/";
  # homarr-labs/dashboard-icons' svg/authelia.svg (pins/default.nix icons).
  icon = "authelia";
  # core (docs/catalog-entries.md, "Core provider tiers"): sso.provider's default.
  # A test checks exactly one SSO provider is core (tests/unit/sso.nix).
  tier = "core";
  inherit service;
  capabilities = {
    native = true;
    mfa = true;
    passkeys = true;
    adminUi = false;
  };
  # https://auth.<domain>, the same URL Dex's own issuer is - the same for
  # every client (its id, ignored): switching sso.provider moves nothing.
  # Called by modules/vars/derived/features.nix's sso.issuer, by the
  # selected provider, for a provider whose issuer differs per client
  # (Kanidm's).
  issuer = derived: _clientId: "https://${derived.sso.host}";
  # Its own forward-auth endpoint (authelia.com/configuration/miscellaneous/
  # server-endpoints-authz): apps.<name>.auth (modules/k8s/apps/auth.nix,
  # modules/core/gateway/caddy) read this instead of keeping the generic
  # oauth2-proxy, on whichever runtime is selected. `net` (lib/network/
  # net.nix's serviceUrl) comes from the caller's own `nixlab` argument
  # (nixlab.net): this file loads before nixlab is built (nixlab.interfaces,
  # modules/interfaces.nix), so it can't reach lib/ itself
  # (tests/unit/repo.nix no-cross-imports).
  forwardAuth =
    derived: net:
    let
      s = service derived;
    in
    if derived.kube then
      net.serviceUrl {
        inherit (s) name namespace;
        path = s.forwardAuthPath;
      }
    else
      "http://127.0.0.1:${toString s.port}${s.forwardAuthPath}";
  # The lab's people (users.<name>: lib/catalog/users.nix, core/sso's
  # `users`): every one an account in its users file (users_database.yml,
  # native.nix and kubernetes.nix), with their name, email and groups (an
  # admin's with the admins group), and a password generated for them
  # (the Secret authelia, key password-<name>); a second factor of their
  # own, registered from its portal.
  users = {
    provisions = true;
    how = "an account each in its users file";
    carries = [
      "displayName"
      "email"
      "groups"
      "admin"
    ];
    # Its users file is generated, so a user no longer declared isn't in
    # it: their login is refused. Nothing of theirs is deleted: the second
    # factors they registered stay in its database (declared again, they
    # have them again), and their accounts in apps are the apps'.
    removed = "left out of its users file: their login is refused; the second factors they registered stay in its database";
  };
  # Not the VPN pod's own (Dex's niche, kubernetesModule's Dex-shaped
  # consumer, modules/k8s/platform/vpn/): a standalone deployment, picked up
  # generically (core/sso/default.nix topLevelModules) instead of every
  # provider's name.
  standalone = true;
  # Its Kubernetes deployment, unapplied (a module of the top-level
  # evaluation, nixlab.modules.nixidy.sso, self-gated: kubernetes.nix).
  kubernetesModule = import ./kubernetes.nix;
  # Its native deployment, unapplied (a module of the top-level evaluation,
  # nixlab.modules.nixos.sso, self-gated: native.nix) -
  # capabilities.native: true, unlike Dex's.
  nativeModule = import ./native.nix;
  # sso.enable needs none of these (modules/vars/derived/assertions.nix):
  # unlike Dex, Authelia isn't the VPN pod's own (its users are the lab's
  # people, read as data, not a live VPN) and its own TLS
  # is cert-manager's listener certificate on Kubernetes (optional: its
  # route still works, over HTTP, without one) or the native gateway's own
  # (native.nix, Caddy's internal CA) - never a hard requirement.
  requires = _: [ ];
  # Authelia's own forward-auth endpoint (forwardAuth, above) is always
  # there once Authelia is: the generic native oauth2-proxy never runs
  # for it (modules/core/gateway/caddy's usingProvider), so nothing to
  # wait on.
  nativeProvisioningUnit = _: null;
}
