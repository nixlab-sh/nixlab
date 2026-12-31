# { lib, ... }: nixpkgs' own NixOS module (services.umami), natively, and as
# a NixOS image on Kubernetes (lib/catalog/oci.nix) when allowed
# (apps.umami.nixosImage = true). No `kubernetes` side of its own: nixpkgs'
# module is already well maintained, so it's this entry's one recommended
# form (docs/catalog-entries.md, "Catalog tiers") - no official image or
# chart to keep in parity with it. Its own PostgreSQL
# (services.umami.createPostgresqlDatabase, its own default: unix-socket
# peer auth, no password), kept local like catalog/immich.nix's.
{ lib, ... }:

let
  # Not its own default (3000): already catalog/forgejo.nix's, and the
  # generic VM test can pack two native apps onto the same node (tests/
  # generate/catalog.nix), where two native apps can't share a port.
  port = 3300;
  # nixpkgs' module runs Umami with serviceConfig.DynamicUser = true (an
  # ephemeral user, no fixed uid): refused for a NixOS image, which can't
  # make one (no mount namespace: docs/catalog-entries-writing.md, "The
  # minimal entry"). Given a static user instead (native.extra below),
  # pinned the same reasoning catalog/immich.nix gives its own immichUid:
  # the image rebuilds this user fresh every boot, with nothing persisted
  # to keep a dynamic allocation the same twice running.
  umamiUid = 10001;
  # Its database (services.umami.createPostgresqlDatabase's own
  # PostgreSQL): kept local, a live-files backup, not a pg_dump - the same
  # reasoning catalog/immich.nix gives its own (this one holds page views
  # and referrers, nothing nixlab treats as precious enough to need more).
  # nixpkgs' own default dataDir is a versioned subdirectory of this
  # (nixos/modules/services/databases/postgresql.nix, cfg.package.psqlSchema):
  # this volume is the directory it's under, same as Immich's.
  database = {
    size = "5Gi";
    native = "/var/lib/postgresql";
  };
in
{
  meta = {
    category = "Analytics";
    title = "Umami";
    icon = "umami";
    description = ''Privacy-friendly, cookieless web analytics: page views, referrers and visits, shared with nobody outside your lab. Its default account, "admin" with the password "umami", is forced to change its password at first login.'';
    homepage = "https://umami.is";
    health = "/";
    exposure = "lan";
    # One recommended form: its NixOS module, already well maintained
    # upstream, so there's no Kubernetes side to switch to (docs/catalog-
    # entries.md, "Catalog tiers").
    tier = "standard";
  };
  # None of the lab-wide settings fit it (docs/configuration.md, "Settings
  # for every app"): it has no sign-ups (an admin adds every other account
  # from its own Settings > Users page, never a public one), no mailer (no
  # password reset or invitation emails) and no server-side time zone (its
  # reports use each signed-in person's own, from their browser, not a
  # setting here). Its own admin account isn't nixlab's firstAdmin either:
  # Umami seeds one itself at its first start ("admin", password "umami",
  # forced to change it at first login since 3.5.0, confirmed by nixpkgs'
  # own nixos/tests/web-apps/umami.nix) - nixlab can't make that password
  # one of your generated secrets without a stable, documented API to
  # change it by, so it's left as Umami's own onboarding step instead
  # (meta.description above says so).
  #
  # labSettings.users (lib/catalog/users.nix) isn't wired either, for the
  # same reason: making the lab's people accounts here would mean driving
  # Umami's own user API the way catalog/jellyfin.nix drives Jellyfin's,
  # and that contract isn't documented stably enough yet to do safely. Add
  # each person an account yourself, from Umami's own Settings > Users
  # page, until it is.
  secrets.session.secret.generate = 32;
  volumes.var-lib-postgresql = database;
  native = {
    inherit port;
    nixos = app: {
      services.umami = {
        enable = true;
        settings = {
          # The gateway may be on another node (the firewall still keeps
          # the port to it): the module's own default, localhost only,
          # never reaches it.
          HOSTNAME = "0.0.0.0";
          PORT = port;
          APP_SECRET_FILE = app.secretFiles.session.secret;
          # Umami's own telemetry to umami.is, not nixlab's: off, the same
          # reasoning this entry exists for in the first place
          # (docs/about.md's Privacy section).
          DISABLE_TELEMETRY = true;
        };
      };
    };
    # A static user instead of the module's own DynamicUser (umamiUid
    # above): required for the NixOS image (apps.umami.nixosImage),
    # harmless natively. Its name ("umami") still matches
    # createPostgresqlDatabase's own unix-socket peer auth. (Only with the
    # service on: apps.umami.native can turn it off.)
    extra =
      _:
      { config, lib, ... }:
      lib.mkIf config.services.umami.enable {
        users.users.umami = {
          isSystemUser = true;
          group = "umami";
          uid = umamiUid;
        };
        users.groups.umami.gid = umamiUid;
        systemd.services.umami.serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "umami";
          Group = "umami";
        };
      };
  };
  # Its database is a real PostgreSQL server kept local (database above),
  # not a plain file: no load path for it exists yet (docs/catalog-
  # entries-writing.md, "The import section"), the same reasoning
  # catalog/immich.nix gives for leaving its own undeclared.
}
