{ lib, images, ... }:

let
  port = 8222;
  # The image follows nixpkgs, not the other way (`version` below):
  # Vaultwarden's newer releases can need a newer rustc than nixpkgs has, so
  # native stays on nixpkgs' own vaultwarden (services.vaultwarden.package,
  # unmodified) and `nix run .#fix` pins the image (pins/default.nix
  # images.vaultwarden) to the same release, read here from its tag
  # (parity.version below; a mismatch turns catalog-parity red).
  imageVersion = lib.pipe images.vaultwarden [
    (lib.splitString "@")
    lib.head
    (lib.splitString ":")
    lib.last
  ];
  # Its data: /var/lib/vaultwarden natively is /data in its image.
  data = {
    size = "1Gi";
    native = "/var/lib/vaultwarden";
    kubernetes = "/data";
  };
  # What both sides start from, as Vaultwarden's settings (natively its
  # NixOS module's config, on Kubernetes the container's environment).
  # Not set on either side: ADMIN_TOKEN, so the admin page (/admin) is
  # disabled; to open it, give it on the side the app runs on.
  settingsOf =
    app:
    let
      sso = app.sso or null;
    in
    {
      DOMAIN = "https://${app.host}";
      # The gateway may be on another node, or a pod: natively the firewall
      # keeps the port to it, on Kubernetes the Service and the namespace's
      # isolation do.
      ROCKET_ADDRESS = "0.0.0.0";
      ROCKET_PORT = port;
    }
    // lib.optionalAttrs (sso != null) {
      # Signing in through SSO; new accounts still follow sign-ups.
      # Vaultwarden reads any setting from <NAME>_FILE: the client secret
      # is a file on both sides, never a value.
      SSO_ENABLED = true;
      SSO_AUTHORITY = sso.issuer;
      SSO_CLIENT_ID = sso.clientId;
    };
  # The lab-wide settings it takes (labSettings below), as its own settings
  # (both sides: natively its NixOS module's config, on Kubernetes its
  # environment). Sign-ups: "closed" (the default) lets nobody make an
  # account (anyone finding the page could otherwise; for your first one,
  # apps.vaultwarden.signups = "invite" or "open", push, sign up, then
  # remove it), "invite" only those an organization invites, "open" anyone.
  signupsOf = signups: {
    SIGNUPS_ALLOWED = signups == "open";
    INVITATIONS_ALLOWED = signups != "closed";
  };
  # Its email (mail): STARTTLS, or TLS from the first byte on port 465. The
  # password, with a user, is a file (Vaultwarden reads any setting from
  # <NAME>_FILE natively) or the Secret's key (on Kubernetes).
  mailOf =
    mail:
    {
      SMTP_HOST = mail.host;
      SMTP_PORT = mail.port;
      SMTP_FROM = mail.from;
      SMTP_SECURITY = if mail.port == 465 then "force_tls" else "starttls";
    }
    // lib.optionalAttrs (mail.user != null) { SMTP_USERNAME = mail.user; };
  # A setting as the environment has it.
  str = v: if builtins.isBool v then lib.boolToString v else toString v;
  # The defaults the two sides share (parity): the settings above, the
  # admin page, and who reaches the port.
  shared = [
    "DOMAIN"
    "ROCKET_ADDRESS"
    "ROCKET_PORT"
    "SIGNUPS_ALLOWED"
    "INVITATIONS_ALLOWED"
    "TZ"
    "SSO_ENABLED"
    "SSO_AUTHORITY"
    "SSO_CLIENT_ID"
  ];
  adminKeys = [
    "ADMIN_TOKEN"
    "ADMIN_TOKEN_FILE"
    "DISABLE_ADMIN_TOKEN"
  ];
  sharedOf = c: lib.mapAttrs (_: str) (lib.filterAttrs (n: v: lib.elem n shared && v != null) c);
in
{
  # nixpkgs' vaultwarden is the source of truth (the default): the image's
  # tag is its version (set by `nix run .#fix`, never bumped by Renovate).
  version.follows = "nixpkgs";
  # The lab-wide settings it takes (docs/configuration.md, "Settings for
  # every app"), on both sides (signupsOf and mailOf above). Its time zone:
  # TZ, its logs' and its emails' times.
  labSettings = {
    signups = {
      can = [
        "closed"
        "invite"
        "open"
      ];
      native = app: { services.vaultwarden.config = signupsOf app.signups; };
      kubernetes = app: { env = signupsOf app.signups; };
    };
    mail = {
      native =
        app:
        {
          services.vaultwarden.config =
            mailOf app.mail
            // lib.optionalAttrs (app.mail.user != null) {
              SMTP_PASSWORD_FILE = "/run/credentials/vaultwarden.service/smtp-password";
            };
        }
        // lib.optionalAttrs (app.mail.user != null) {
          systemd.services.vaultwarden.serviceConfig.LoadCredential = [
            "smtp-password:${app.mail.passwordFile}"
          ];
        };
      kubernetes = app: {
        env = mailOf app.mail;
        secretEnv = lib.optionalAttrs (app.mail.user != null) { SMTP_PASSWORD = app.mail.passwordRef; };
      };
    };
    timeZone = {
      native = app: { services.vaultwarden.config.TZ = app.timeZone; };
      kubernetes = app: { env.TZ = app.timeZone; };
    };
  };
  meta = {
    category = "Security";
    title = "Vaultwarden";
    icon = "vaultwarden";
    description = "Password manager, compatible with the Bitwarden apps.";
    homepage = "https://github.com/dani-garcia/vaultwarden";
    health = "/alive";
    # Only your VPN users reach it, through the VPN (apps.vaultwarden.exposure
    # to change it): a password vault isn't for every device on the LAN.
    exposure = "vpn";
    # Full runtime switching: native + Kubernetes (its image), handover and
    # parity, both below (docs/catalog-entries.md, "Catalog tiers").
    tier = "popular";
    # Single sign-on (sso.enable): "Use single sign-on" on the login page.
    # The vault's master password is still asked for (it encrypts it).
    sso.redirectPaths = [ "/identity/connect/oidc-signin" ];
  };
  native = {
    inherit port;
    nixos =
      app:
      let
        sso = app.sso or null;
      in
      {
        services.vaultwarden = {
          enable = true;
          config =
            settingsOf app
            // {
              # Its state (above), kept and backed up: the module's own
              # default depends on the node's stateVersion
              # (/var/lib/bitwarden_rs before 24.11).
              DATA_FOLDER = "/var/lib/vaultwarden";
            }
            // lib.optionalAttrs (sso != null) {
              SSO_CLIENT_SECRET_FILE = "/run/credentials/vaultwarden.service/client-secret";
            };
        };
      }
      // lib.optionalAttrs (sso != null) {
        systemd.services.vaultwarden.serviceConfig.LoadCredential = "client-secret:${sso.secretFile}";
      };
    # Its unit's own directory to match, whatever the stateVersion (the
    # module sets it, so it's forced here, not a default in nixos), and
    # what an earlier nixlab left in /var/lib/bitwarden_rs (not kept across
    # reboots, nor backed up) brought over once, never over data of its own.
    # (Only with the service on: apps.vaultwarden.native can turn it off.)
    extra =
      _:
      { config, pkgs, ... }:
      lib.mkIf config.services.vaultwarden.enable {
        systemd.services.vaultwarden.serviceConfig = {
          StateDirectory = lib.mkForce "vaultwarden";
          ExecStartPre = [
            "+${pkgs.writeShellScript "vaultwarden-from-bitwarden-rs" ''
              old=/var/lib/bitwarden_rs new=/var/lib/vaultwarden
              if [ -e "$old/db.sqlite3" ] && [ ! -e "$new/db.sqlite3" ]; then
                echo "bringing Vaultwarden's data over from $old"
                cp -a "$old/." "$new/"
                mv "$old" "$old.moved-to-vaultwarden"
              fi
            ''}"
          ];
        };
      };
  };
  # Its official image, as an unprivileged user (it runs as any user when
  # its port is above 1024), with its data in /data.
  kubernetes =
    app:
    let
      sso = app.sso or null;
    in
    {
      image = images.vaultwarden;
      runAsUser = 1000;
      container.securityContext.capabilities.drop = [ "ALL" ];
      env =
        settingsOf app
        // {
          DATA_FOLDER = "/data";
        }
        # (The Secret sso-vaultwarden, mounted there by the platform.)
        // lib.optionalAttrs (sso != null) { SSO_CLIENT_SECRET_FILE = sso.secretFile; };
    };
  volumes = { inherit data; };
  # Both sides: the same URL, port and sign-in settings, sign-ups and time
  # zone (the lab's: closed by default), the
  # admin page closed (no admin token, here or in a file of settings), and
  # the port reached only through the gateway (natively the module doesn't
  # open it in the firewall, nor serve it with its own nginx: the platform
  # opens it to the gateway; on
  # Kubernetes no host port or host network, behind the namespace's
  # isolation).
  parity = {
    native =
      config:
      let
        cfg = config.services.vaultwarden;
      in
      sharedOf cfg.config
      // {
        # The image follows this (imageVersion above): a mismatch means
        # nixpkgs' vaultwarden and pins/default.nix's images.vaultwarden
        # drifted apart.
        inherit (cfg.package) version;
        # Where its data is, on Kubernetes' terms (its volume).
        dataFolder =
          if cfg.config.DATA_FOLDER == data.native then data.kubernetes else cfg.config.DATA_FOLDER;
        adminPage =
          if lib.any (n: (cfg.config.${n} or null) != null) adminKeys || cfg.environmentFile != [ ] then
            "open"
          else
            "closed";
        reachedBy =
          if
            !config.networking.firewall.enable
            || cfg.configureNginx
            || lib.elem cfg.config.ROCKET_PORT config.networking.firewall.allowedTCPPorts
          then
            "anyone"
          else
            "gateway";
      };
    kubernetes =
      k:
      let
        inherit (k) args;
        env = args.env or { };
      in
      sharedOf env
      // {
        # The pinned image's own tag (imageVersion above).
        version = imageVersion;
        dataFolder = env.DATA_FOLDER or "data";
        adminPage =
          if lib.any (n: (env.${n} or null) != null || (args.secretEnv or { }) ? ${n}) adminKeys then
            "open"
          else
            "closed";
        reachedBy =
          if
            !(args.isolation or true)
            || (args.pod.hostNetwork or false)
            || lib.any (p: p ? hostPort) (args.container.ports or [ ])
          then
            "anyone"
          else
            "gateway";
      };
  };
  # Its data (above) at its default path already has its own
  # docker.io/vaultwarden/server layout (DATA_FOLDER): no path override
  # needed. ghcr.io/dani-garcia/vaultwarden is the same project's own image,
  # published on GitHub Container Registry instead of Docker Hub: the same
  # layout. Its database (db.sqlite3) is a plain file in that one volume:
  # carried with it, no load step of its own (import.database = "sqlite").
  import = {
    alternatives = [ "ghcr.io/dani-garcia/vaultwarden" ];
    database = "sqlite";
  };
}
