# Settings for every app (mail, signups, timeZone, firstAdmin: the contract
# lib/catalog/app-settings.nix, each entry's labSettings its own mapping):
# set once for the lab, each entry's mapping rendered natively (its NixOS
# settings, on its node) and on Kubernetes (its image's or chart's
# arguments), one app's own over the lab's, and a setting an app doesn't
# take warned about (the lab's) or refused (its own), never ignored.
{
  lib,
  baseVars,
  expect,
  is,
  master,
  mkTestLab,
  typedVars,
  variants,
}:

let
  nixlabDeps = import ../nixlab-deps.nix { inherit lib; };
  contract = nixlabDeps.nixlab.catalog.appSettings;
  # The lab-wide settings, as a user sets them once.
  lab = {
    mail = {
      host = "smtp.example.org";
      from = "lab@example.org";
      user = "lab";
    };
    signups = "open";
    timeZone = "Europe/Berlin";
    firstAdmin.name = "egor";
  };

  # Natively (the catalog's pilot lab, no Kubernetes), with Forgejo too,
  # and Vaultwarden's own sign-ups over the lab's.
  m = master (
    mkTestLab (
      lib.recursiveUpdate variants.catalog {
        overrides = lab // {
          apps = {
            forgejo.enable = true;
            vaultwarden.signups = "invite";
          };
        };
      }
    )
  );
  vw = m.services.vaultwarden.config;
  fj = m.services.forgejo.settings;

  # On Kubernetes (the base lab runs k3s): the arguments of each app's
  # Kubernetes side, as the catalog maps them.
  catalogWith =
    vars:
    import ../../modules/apps/catalog.nix {
      inherit lib;
      userVars = typedVars (lib.recursiveUpdate baseVars vars);
    };
  apps = {
    vaultwarden = {
      enable = true;
      exposure = "lan";
    };
    forgejo.enable = true;
    jellyfin.enable = true;
    navidrome.enable = true;
  };
  c = catalogWith (lab // { inherit apps; });
  v = typedVars (lib.recursiveUpdate baseVars (lab // { inherit apps; }));
  settingsOf = n: c.settingsOf n v.apps.${n};
  argsOf = n: (c.kubernetesArgs n (settingsOf n)).args;
  kv = argsOf "vaultwarden";
  kf = (argsOf "forgejo").values.gitea;
  errorsWith = own: (catalogWith (lab // { apps = lib.recursiveUpdate apps own; })).formErrors;
  has = s: lib.any (lib.hasInfix s);
in
{
  app-settings = expect "app-settings" [
    # The contract.
    (is
      (
        contract.settings == [
          "mail"
          "signups"
          "timeZone"
          "firstAdmin"
          "users"
        ]
        && contract.labOnly == [ "users" ]
        && contract.defaults.signups == "closed"
        && contract.entryErrors "x" { labSettings.colour = { }; } != [ ]
        && contract.entryErrors "x" { labSettings.signups.can = [ "open" ]; } != [ ]
        && contract.entryErrors "x" { labSettings.signups.can = [ "closed" ]; } == [ ]
        && lib.all (n: contract.entryErrors n nixlabDeps.nixlab.catalog.entries.${n} == [ ]) (
          lib.attrNames nixlabDeps.nixlab.catalog.entries
        )
      )
      "the contract: its five settings (users the lab's people, not set here), sign-ups closed by default, and every entry's labSettings only those (a signups mapping always has \"closed\")"
    )

    # Natively.
    (is
      (
        vw.SMTP_HOST == "smtp.example.org"
        && vw.SMTP_PORT == 587
        && vw.SMTP_SECURITY == "starttls"
        && vw.SMTP_FROM == "lab@example.org"
        && vw.SMTP_USERNAME == "lab"
        && vw.SMTP_PASSWORD_FILE == "/run/credentials/vaultwarden.service/smtp-password"
        && lib.elem "smtp-password:/run/secrets/nixlab-vaultwarden-mail-password" (
          lib.toList m.systemd.services.vaultwarden.serviceConfig.LoadCredential
        )
        && m.sops.secrets ? nixlab-vaultwarden-mail-password
        && !vw.SIGNUPS_ALLOWED
        && vw.INVITATIONS_ALLOWED
        && vw.TZ == "Europe/Berlin"
      )
      "natively, Vaultwarden gets the lab's mail (its password a sops secret, read with LoadCredential), its own sign-ups (invite) over the lab's, and the time zone"
    )
    (is (
      fj.mailer.ENABLED
      && fj.mailer.SMTP_ADDR == "smtp.example.org"
      && fj.mailer.PROTOCOL == "smtp+starttls"
      && fj.mailer.USER == "lab"
      && m.services.forgejo.secrets.mailer.PASSWD == "/run/secrets/nixlab-forgejo-mail-password"
      && !fj.service.DISABLE_REGISTRATION
      && !fj.service.ALLOW_ONLY_EXTERNAL_REGISTRATION
      && fj.time.DEFAULT_UI_LOCATION == "Europe/Berlin"
      && lib.hasInfix "egor" m.systemd.services.forgejo-admin.script
    ) "natively, Forgejo gets the lab's mail, open sign-ups, the time zone, and the first admin's name")
    (is (
      m.time.timeZone == "Europe/Berlin"
      && m.systemd.services.jellyfin.environment.TZ == "Europe/Berlin"
      && m.services.uptime-kuma.settings.TZ == "Europe/Berlin"
    ) "the time zone is the nodes' and the apps'")

    # On Kubernetes.
    (is
      (
        kv.env.SMTP_HOST == "smtp.example.org"
        && kv.env.SMTP_FROM == "lab@example.org"
        &&
          kv.secretEnv.SMTP_PASSWORD == {
            secret = "vaultwarden-mail";
            key = "password";
          }
        && kv.env.SIGNUPS_ALLOWED
        && kv.env.TZ == "Europe/Berlin"
        && (settingsOf "vaultwarden").secretFiles.mail.password == "/nixlab/secrets/mail/password"
      )
      "on Kubernetes, Vaultwarden's image gets the same: its mail password from the Secret vaultwarden-mail, open sign-ups, the time zone"
    )
    (is (
      kf.config.mailer.SMTP_ADDR == "smtp.example.org"
      &&
        kf.additionalConfigFromEnvs == [
          {
            name = "FORGEJO__MAILER__PASSWD";
            valueFrom.secretKeyRef = {
              name = "forgejo-mail";
              key = "password";
            };
          }
        ]
      && !kf.config.service.DISABLE_REGISTRATION
      && kf.config.time.DEFAULT_UI_LOCATION == "Europe/Berlin"
    ) "on Kubernetes, Forgejo's chart gets the same, its mail password from the Secret forgejo-mail")
    (is
      (
        (settingsOf "jellyfin").firstAdmin == {
          name = "egor";
          email = null;
          passwordFile = "/nixlab/secrets/admin-account/password";
          passwordRef = {
            secret = "jellyfin-admin-account";
            key = "password";
          };
        }
        && (settingsOf "jellyfin").signups == "closed"
        && (argsOf "jellyfin").env.TZ == "Europe/Berlin"
        && !((settingsOf "jellyfin") ? mail)
      )
      "Jellyfin: the first admin's name and generated password, sign-ups closed (it has no others), the time zone, and no mail (it takes none)"
    )

    # Nothing ignored silently.
    (is
      (
        has "signups = \"open\" is set for the lab, but jellyfin (Jellyfin) has no such sign-ups" c.warnings
        && has "mail is set for the lab, but jellyfin (Jellyfin) doesn't take it" c.warnings
        && has "firstAdmin is set for the lab, but navidrome" c.warnings
        && has "firstAdmin is set for the lab, but vaultwarden (Vaultwarden) doesn't take it" c.warnings
        && !(has "is set for the lab, but vaultwarden (Vaultwarden) has no such sign-ups" c.warnings)
        && !(lib.any (s: has "${s} is set for the lab, but vaultwarden" c.warnings) [
          "mail"
          "timeZone"
        ])
        && !(has "forgejo (Forgejo)" c.warnings)
      )
      "a lab-wide setting an app doesn't take, or a sign-up mode it doesn't have, is warned about, naming the app (and only then)"
    )
    (is (
      has "apps.jellyfin.mail: Jellyfin doesn't take mail" (errorsWith {
        jellyfin.mail = {
          host = "smtp.example.org";
          from = "x@example.org";
        };
      })
      && has "apps.jellyfin.signups = \"open\": Jellyfin has no such sign-ups" (errorsWith {
        jellyfin.signups = "open";
      })
      && !(has "apps.vaultwarden.signups" (errorsWith {
        vaultwarden.signups = "invite";
      }))
    ) "an app's own setting it doesn't take, or a mode it doesn't have, is refused")
  ];
}
