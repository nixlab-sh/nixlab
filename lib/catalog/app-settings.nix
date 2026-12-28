# Settings for every app (docs/configuration.md, "Settings for every app"):
# what catalog entries used to repeat under app-specific names (sign-ups as
# SIGNUPS_ALLOWED or DISABLE_REGISTRATION, SMTP_HOST, each entry's own
# first-admin account), set once for the lab and once per app at most:
#
#   mail        one SMTP account: host, port, from, user (its password a
#               secret, never in Nix)
#   signups     "closed" (the default), "open", or "invite" (only where an
#               app has invitations)
#   timeZone    the lab's time zone (every node's too)
#   firstAdmin  the account an app makes at its first start: its name (and
#               email, for an app signing in by email), its password
#               generated into the app's own Secret <app>-admin-account
#   users       an account for each of the lab's people (vars.nix's
#               users.<name>: lib/catalog/users.nix, their contract), for
#               an app without single sign-on: each one's first password
#               generated into the app's own Secret <app>-user-<name>; a
#               user no longer declared disabled, never deleted
#
# This file is the contract: the settings' types (vars.nix's lab-wide ones,
# modules/apps/settings/options.nix, and apps.<name>.<setting>,
# modules/vars/options.nix's appOptions), the Secrets they bring, and what
# an app gets (resolve). An entry says which ones it takes, as data, in
# its own `labSettings` (docs/catalog-entries-writing.md):
#
#   labSettings.<setting> = {
#     native = app: { <its NixOS settings> };          # optional
#     kubernetes = app: { <its Kubernetes side's> };   # optional
#     can = [ "closed" "open" ];                       # signups: its modes
#     defaults = { name = "admin"; };                  # firstAdmin: its own
#   };
#
# (users isn't a lab-wide setting of this file's own: vars.nix's users
# are the people, declared once for the whole lab, modules/users/; an app
# taking it gets app.users = { people; sync; }, users.nix's.)
#
# lib/catalog/catalog.nix renders the fragments: natively (and in a NixOS
# image) next to the entry's own NixOS settings, on its Kubernetes side over
# the entry's own values, under yours (apps.<name>.native / .kubernetes)
# either way. Each fragment reads the resolved value from `app` (app.mail,
# app.signups, app.timeZone, app.firstAdmin), as the entry's own sides can.
# No setting knows any app, and no shared code knows which app takes which.
{ lib }:

let
  inherit (lib) mkOption types;
  names = import ../helpers/names.nix { inherit lib; };
  people = import ./users.nix { inherit lib; };
  timeZoneType = types.addCheck types.str names.isTimeZone // {
    description = "time zone (Region/City like \"Europe/Berlin\", or UTC: timedatectl list-timezones lists them)";
  };
  signupModes = [
    "closed"
    "open"
    "invite"
  ];
  mailType = types.submodule {
    options = {
      host = mkOption {
        type = types.str;
        example = "smtp.example.org";
        description = "The SMTP server.";
      };
      port = mkOption {
        type = types.port;
        default = 587;
        description = "Its port: 587 (STARTTLS) or 465 (TLS from the first byte).";
      };
      from = mkOption {
        type = types.str;
        example = "lab@example.org";
        description = "The address the apps send from.";
      };
      user = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Its login, when it needs one. Its password is one of your secrets (passwordSecret), never in Nix.";
      };
      passwordSecret = mkOption {
        type = types.str;
        default = "mail_password";
        description = "With user: the name of its password among your secrets (`nixlab secrets set mail_password`). Each app taking mail gets it in its own Secret, <app>-mail (key password).";
      };
    };
  };
  adminOptions = {
    name = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Its name. Default: each app's own (the catalog page's Lab-wide column).";
    };
    email = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Its email, for an app that has one for it (some sign in with it). Default: each app's own.";
    };
  };
in
rec {
  # The settings, in the order they're listed.
  settings = [
    "mail"
    "signups"
    "timeZone"
    "firstAdmin"
    "users"
  ];
  inherit signupModes;
  # The ones vars.nix doesn't set here (labOptions): the users are the
  # lab's people (modules/users/), not an app setting, and an app not
  # making accounts for them isn't warned about (most apps sign them in
  # with single sign-on, or are one person's; the catalog's Lab-wide
  # column says which make them).
  labOnly = [ "users" ];
  # What each lab-wide one is when vars.nix doesn't say: a setting differing
  # from this was set by you (problemsOf warns when an app doesn't take it).
  defaults = {
    mail = null;
    signups = "closed";
    timeZone = "UTC";
    firstAdmin = {
      name = null;
      email = null;
    };
    users = { };
  };

  # vars.nix's lab-wide settings (modules/apps/settings/options.nix).
  labOptions = {
    mail = mkOption {
      type = types.nullOr mailType;
      default = defaults.mail;
      example = lib.literalExpression ''{ host = "smtp.example.org"; from = "lab@example.org"; user = "lab@example.org"; }'';
      description = "The SMTP account every app that sends email uses (password reset, invitations, notifications): host, port, from, and user (its password: `nixlab secrets set mail_password`). apps.<name>.mail for one of its own. Null: none.";
    };
    signups = mkOption {
      type = types.enum signupModes;
      default = defaults.signups;
      description = "Whether people can make their own account in the apps: \"closed\" (the default: an admin makes them, or single sign-on does), \"open\" (anyone reaching the app), or \"invite\" (only invited people: for the apps that have invitations). apps.<name>.signups for one app.";
    };
    timeZone = mkOption {
      type = timeZoneType;
      default = defaults.timeZone;
      description = "The lab's time zone: every node's (schedules follow it), and every app's that takes one. apps.<name>.timeZone for one app.";
    };
    firstAdmin = mkOption {
      type = types.submodule { options = adminOptions; };
      default = { };
      description = "The admin account an app makes at its first start (for the apps that have one), its password generated: `nixlab secrets get <app>_admin_account_password`. apps.<name>.firstAdmin for one app.";
    };
  };

  # apps.<name>.<setting>: one app's own, over the lab-wide one (null: the
  # lab-wide one).
  appOptions = {
    mail = mkOption {
      type = types.nullOr mailType;
      default = null;
      description = "Its own SMTP account, instead of the lab-wide mail (same fields). For an app with mail in the catalog's Lab-wide column.";
    };
    signups = mkOption {
      type = types.nullOr (types.enum signupModes);
      default = null;
      description = "Its own sign-ups, instead of the lab-wide signups: \"closed\", \"open\" or \"invite\", as far as the app has them (the catalog's Lab-wide column).";
    };
    timeZone = mkOption {
      type = types.nullOr timeZoneType;
      default = null;
      description = "Its own time zone, instead of the lab-wide timeZone.";
    };
    firstAdmin = mkOption {
      type = types.nullOr (types.submodule { options = adminOptions; });
      default = null;
      description = "Its own first admin account's name or email, over the lab-wide firstAdmin. Only at its first start: renaming it later doesn't rename an account the app made already.";
    };
    users = mkOption {
      type = types.nullOr (types.listOf types.str);
      default = null;
      example = [ "alice" ];
      description = "Which of the lab's users (users.<name>) get an account in it, for an app that makes them (the catalog's Lab-wide column: users). Default: all of them. One left out (or removed) has theirs disabled, never deleted.";
    };
  };

  # The Secrets a setting brings to an app taking it (lib/catalog/catalog.nix
  # secrets): its first admin's password, generated like every catalog
  # secret (the Secret <app>-admin-account, the value
  # <app>_admin_account_password); its mail password, the lab's one value
  # (mail.passwordSecret) in a Secret of its own (<app>-mail).
  secrets = {
    firstAdmin = {
      admin-account.password.generate = 24;
    };
    mail = mail: {
      mail.password = {
        name = mail.passwordSecret;
        external = "the password of your SMTP account (mail.user: the apps' email)";
      };
    };
  };
  # Where each one's file is (its key in the Secret above): the fragments'
  # passwordFile, and passwordRef ({ secret; key; }, a Secret's key, for a
  # Kubernetes side reading it from the environment or its values).
  secretKeys = {
    firstAdmin = {
      secret = "admin-account";
      key = "password";
    };
    mail = {
      secret = "mail";
      key = "password";
    };
  };

  # The lab-wide settings as the rest of nixlab reads vars.nix (a setting
  # left null is absent there, e.g. no mail, or mail without a user): each
  # one whole, the defaults filled back in.
  mailOf = mail: if mail == null then null else { user = null; } // mail;
  normalizeLab = vars: {
    mail = mailOf (vars.mail or null);
    signups = vars.signups or defaults.signups;
    timeZone = vars.timeZone or defaults.timeZone;
    firstAdmin = defaults.firstAdmin // (vars.firstAdmin or { });
    # The people, as an app sees them (no VPN devices).
    users = lib.mapAttrs (_: u: {
      inherit (u) email displayName;
      groups = u.groups or [ ];
      admin = u.admin or false;
    }) (vars.users or { });
  };

  # The values an app gets, before its entry says which it takes: its own
  # (a, apps.<name>) over the lab's (lab: vars.nix's, null: the defaults
  # above).
  valuesOf =
    { lab, a }:
    let
      l = if lab == null then defaults else lab;
      own = s: a.${s} or null;
      admin = lib.filterAttrs (_: v: v != null) (lib.defaultTo { } (own "firstAdmin"));
    in
    {
      mail = mailOf (if own "mail" != null then own "mail" else l.mail);
      signups = lib.defaultTo l.signups (own "signups");
      timeZone = lib.defaultTo l.timeZone (own "timeZone");
      firstAdmin = lib.filterAttrs (_: v: v != null) l.firstAdmin // admin;
      users =
        if own "users" == null then
          l.users or { }
        else
          lib.filterAttrs (n: _: lib.elem n (own "users")) (l.users or { });
    };

  # What an app gets as `app.<setting>`, for each setting its entry takes:
  #   mail        null, or { host; port; from; user; passwordSecret;
  #               passwordFile; passwordRef; } (the last two null without
  #               a user)
  #   signups     its mode ("closed" when the one asked for isn't one of
  #               its own: problemsOf says so)
  #   timeZone    the time zone
  #   firstAdmin  { name; email; passwordFile; passwordRef; } (name and
  #               email the entry's defaults unless set; email may be null)
  #   users       { people; sync; } (users.nix): every user but one named
  #               like its first admin (that account is the first admin's,
  #               made already)
  # file: secret -> key -> its file where the app runs; ref: secret -> key
  # -> { secret = <its Secret's name>; key; }.
  resolve =
    {
      entry,
      values,
      file,
      ref,
    }:
    let
      m = entry.labSettings or { };
      keyOf = s: {
        passwordFile = file secretKeys.${s}.secret secretKeys.${s}.key;
        passwordRef = ref secretKeys.${s}.secret secretKeys.${s}.key;
      };
      can = m.signups.can or [ defaults.signups ];
      firstAdmin = {
        email = null;
      }
      // (m.firstAdmin.defaults or { })
      // values.firstAdmin
      // keyOf "firstAdmin";
      peopleHere =
        lib.mapAttrs
          (
            n: u:
            u
            // {
              secret = people.secretOf n;
              passwordFile = file (people.secretOf n) people.secretKey;
              passwordRef = ref (people.secretOf n) people.secretKey;
            }
          )
          (lib.filterAttrs (n: _: !(m ? firstAdmin) || n != (firstAdmin.name or null)) (values.users or { }));
    in
    lib.optionalAttrs (m ? mail) {
      mail =
        if values.mail == null then
          null
        else
          values.mail
          // (
            if values.mail.user == null then
              {
                passwordFile = null;
                passwordRef = null;
              }
            else
              keyOf "mail"
          );
    }
    // lib.optionalAttrs (m ? signups) {
      signups = if lib.elem values.signups can then values.signups else defaults.signups;
    }
    // lib.optionalAttrs (m ? timeZone) { inherit (values) timeZone; }
    // lib.optionalAttrs (m ? firstAdmin) { inherit firstAdmin; }
    // lib.optionalAttrs (m ? users) {
      users = {
        people = peopleHere;
        sync = people.sync peopleHere m.users.steps;
      };
    };

  # An app's Secrets from the settings it takes (resolved, above): its
  # mail password when its mail has a user; each of its users' first
  # password (users.nix secretsOf). (firstAdmin's is the entry's own,
  # lib/catalog/catalog.nix secrets.of, whatever the lab says.)
  secretsOf =
    app:
    lib.optionalAttrs ((app.mail or null) != null && app.mail.user != null) (secrets.mail app.mail)
    // people.secretsOf ((app.users or { }).people or { });

  # Whether a lab-wide setting was set (differs from its default).
  labSet = lab: s: lab.${s} != defaults.${s};

  # An enabled app's mistakes (errors: its own apps.<name>.<setting> its
  # entry doesn't take, or a sign-up mode it doesn't have) and what it
  # leaves out (warnings: a lab-wide setting you set that it doesn't take,
  # or can't). Nothing is ignored silently.
  problemsOf =
    {
      name,
      entry,
      lab,
      a,
    }:
    let
      m = entry.labSettings or { };
      title = entry.meta.title or name;
      own = s: (a.${s} or null) != null;
      can = m.signups.can or [ defaults.signups ];
      modes = lib.concatMapStringsSep ", " (c: "\"${c}\"") can;
    in
    {
      errors =
        map (
          s:
          "apps.${name}.${s}: ${title} doesn't take ${s} (its catalog entry maps none: the catalog's Lab-wide column). Remove it, and set the app's own option through apps.${name}.native or apps.${name}.kubernetes instead"
        ) (lib.filter (s: own s && !(m ? ${s})) settings)
        ++
          lib.optional (own "signups" && m ? signups && !(lib.elem a.signups can))
            "apps.${name}.signups = \"${a.signups}\": ${title} has no such sign-ups (it has ${modes}): pick one of those"
        ++ map (
          u:
          "apps.${name}.users: \"${u}\" isn't one of the lab's users (users.<name>: ${
            lib.concatStringsSep ", " (lib.attrNames (lab.users or { }))
          })"
        ) (lib.filter (u: !((lab.users or { }) ? ${u})) (if own "users" then a.users else [ ]));
      warnings =
        map (
          s:
          "${s} is set for the lab, but ${name} (${title}) doesn't take it: its catalog entry maps no ${s} (the catalog's Lab-wide column). Set the app's own option through apps.${name}.native or apps.${name}.kubernetes if it has one"
        ) (lib.filter (s: !(lib.elem s labOnly) && labSet lab s && !own s && !(m ? ${s})) settings)
        ++
          lib.optional (m ? signups && !own "signups" && !(lib.elem lab.signups can))
            "signups = \"${lab.signups}\" is set for the lab, but ${name} (${title}) has no such sign-ups (it has ${modes}): it stays \"${defaults.signups}\" (apps.${name}.signups to pick one of its own)";
    };

  # An entry's labSettings that aren't the contract's: an unknown setting,
  # or sign-up modes that aren't ones (each signups mapping has "closed",
  # the default).
  entryErrors =
    name: entry:
    let
      m = entry.labSettings or { };
      can = m.signups.can or [ ];
    in
    map (
      s:
      "catalog/${name}.nix: labSettings.${s} isn't a lab-wide setting (${lib.concatStringsSep ", " settings})"
    ) (lib.filter (s: !(lib.elem s settings)) (lib.attrNames m))
    ++
      lib.optional
        (m ? signups && !(lib.all (c: lib.elem c signupModes) can && lib.elem defaults.signups can))
        "catalog/${name}.nix: labSettings.signups.can lists its sign-up modes, among ${lib.concatStringsSep ", " signupModes}, \"${defaults.signups}\" always"
    ++
      lib.optional (m ? users && !(m.users ? steps))
        "catalog/${name}.nix: labSettings.users needs its steps (steps = { create; enable; disable; }: lib/catalog/users.nix)";
}
