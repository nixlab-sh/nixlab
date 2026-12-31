# The platform's web UIs and the login in front of them. Split from the old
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
    raw
    d
    webUiOf
    webUiSpecs
    adminLoginEmails
    ;
in
{
  options._nixlab.derived = {
    # The platform's web UIs and the internal CA's page, on Kubernetes
    # (modules/k8s/platform/core/web-uis.nix, core/tls/ca-page.nix).
    # Longhorn's, Prometheus' and Alertmanager's have no login of their
    # own: behind nixlab's (adminLogin) on "lan" with single sign-on,
    # otherwise "vpn" for the admin group, never "public" without it.
    webUis = raw "By UI (argocd, longhorn, prometheus, alertmanager, ca): { enable; host; exposure; vpnGroups; login; setting; }: whether it's routed, at which host, its level, the VPN groups it lets in (exposure = \"vpn\"), whether it's behind the login, and where it's set.";
    adminLogin = raw "The login in front of the web UIs without their own (sso.enable): { enable; name; host; exposure; clientId; emails; }: oauth2-proxy at https://admin-login.<domain>, a client of the selected identity provider, letting in the lab's admins (users.<name>.admin), by the email single sign-on gives them (their own).";
  };

  config._nixlab.derived = {
    webUis = lib.mapAttrs webUiOf webUiSpecs;
    adminLogin =
      let
        behind = lib.filter (ui: ui.enable && ui.login) (lib.attrValues d.webUis);
      in
      {
        enable = behind != [ ];
        name = "admin-login";
        host = "admin-login.${config.domain}";
        # Whoever reaches a UI behind it must reach it: public as soon as
        # one of them is.
        exposure = if lib.any (ui: ui.exposure == "public") behind then "public" else "lan";
        clientId = "admin-login";
        # The lab's admins (users.<name>.admin), by the email single
        # sign-on gives them: their own, from every provider (Dex's
        # authproxy header, Authelia's and Kanidm's accounts).
        emails = adminLoginEmails;
      };

  };
}
