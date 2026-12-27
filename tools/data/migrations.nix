# Settings in vars.nix that a nixlab release renamed or removed, which the
# render no longer names (it warns about a setting it doesn't have, or
# ignores it): nixlab doctor lists them, and doctor --fix rewrites the
# plain renames. Evaluated by the tool against your vars.nix as written
# (nix-instantiate, builtins only):
#   nix-instantiate --eval --strict --json migrations.nix --arg path ./vars.nix
# Each finding: id; message (what and where it went); fix (by hand, when
# --fix can't); and for a plain rename that's unambiguous: sed (the GNU sed
# -E program that rewrites it) and check (a Nix expression over `v`, the
# rewritten vars.nix, true once it's right). The tool keeps a rewrite only
# when check holds and the finding is gone.
{ path }:

let
  v = import path;
  isSet = x: builtins.isAttrs x;
  attrs = x: if isSet x then x else { };
  # A value as a Nix literal (strings, numbers, booleans; else null: not
  # checked by value).
  lit =
    x:
    if builtins.isString x then
      builtins.replaceStrings [ "\${" ] [ "\\\${" ] (builtins.toJSON x)
    else if builtins.isBool x || builtins.isInt x then
      builtins.toJSON x
    else
      null;
  # A name in a sed -E regex.
  re = builtins.replaceStrings [ "." "+" ] [ "\\." "\\+" ];
  concatMap = f: l: builtins.concatLists (map f l);
  names = s: builtins.attrNames (attrs s);

  # wireguardUsers.<name>.nextcloudUser -> ssoUser (v0.34). One rewrite for
  # every user: only when none of them has both.
  users = attrs (v.wireguardUsers or { });
  oldUsers = builtins.filter (u: isSet users.${u} && users.${u} ? nextcloudUser) (names users);
  bothUsers = builtins.filter (u: users.${u} ? ssoUser) oldUsers;
  nextcloudUser =
    if oldUsers == [ ] then
      [ ]
    else if bothUsers != [ ] then
      [
        {
          id = "nextcloudUser";
          message = "wireguardUsers.<name>.nextcloudUser was renamed to ssoUser (v0.34), and ${builtins.concatStringsSep ", " bothUsers} set both";
          fix = "keep one: remove nextcloudUser from ${builtins.concatStringsSep ", " bothUsers}, and rename it to ssoUser for the other users";
        }
      ]
    else
      [
        {
          id = "nextcloudUser";
          message = "wireguardUsers.<name>.nextcloudUser was renamed to ssoUser (v0.34): ${builtins.concatStringsSep ", " oldUsers}";
          fix = "rename nextcloudUser to ssoUser (same values)";
          sed = "s/\\bnextcloudUser\\b/ssoUser/g";
          check = builtins.concatStringsSep " && " (
            map (
              u:
              let
                val = lit users.${u}.nextcloudUser;
                user = "v.wireguardUsers.${builtins.toJSON u}";
              in
              "!(${user} ? nextcloudUser) && ${user} ? ssoUser"
              + (if val == null then "" else " && ${user}.ssoUser == ${val}")
            ) oldUsers
          );
        }
      ];

  # apps.<name>.nixos -> apps.<name>.native (catalog v2's entries), per
  # app: written as apps.<name>.nixos (dotted) it's rewritten; an app with
  # both is for you to merge.
  apps = attrs (v.apps or { });
  oldApps = builtins.filter (a: isSet apps.${a} && apps.${a} ? nixos) (names apps);
  appsNixos = map (
    a:
    let
      setting = "apps.${a}.nixos";
    in
    if apps.${a} ? native then
      {
        id = "nixos:${a}";
        message = "${setting} was renamed to apps.${a}.native, and apps.${a} sets both";
        fix = "merge ${setting} into apps.${a}.native, then remove it";
      }
    else
      {
        id = "nixos:${a}";
        message = "${setting} was renamed to apps.${a}.native (NixOS settings for the app, over its catalog entry's)";
        fix = "rename apps.${a}.nixos to apps.${a}.native";
        sed = "s/\\b(apps\\.\"?${re a}\"?\\.)nixos\\b/\\1native/g";
        check = "!(v.apps.${builtins.toJSON a} ? nixos) && v.apps.${builtins.toJSON a} ? native";
      }
  ) oldApps;

  # signalProxy.enable, telegramProxy.enable -> apps.<proxy>.enable (v0.33):
  # only when enable is all there is, and apps.<proxy> isn't set yet.
  proxy =
    old: app:
    let
      s = v.${old};
      plain = isSet s && names s == [ "enable" ] && builtins.isBool s.enable;
      taken = isSet (apps.${app} or null);
    in
    if !(v ? ${old}) then
      [ ]
    else if !plain || taken then
      [
        {
          id = old;
          message = "${old} was replaced by apps.${app} (v0.33)";
          fix =
            if taken then
              "apps.${app} is set too: remove ${old}, keeping apps.${app}"
            else
              "set apps.${app}.enable instead of ${old} (the v0.33 upgrade notes)";
        }
      ]
    else
      [
        {
          id = old;
          message = "${old} was replaced by apps.${app} (v0.33)";
          fix = "replace ${old}.enable with apps.${app}.enable";
          sed = builtins.concatStringsSep "; " [
            "s/^([[:space:]]*)${old}\\.enable([[:space:]]*=)/\\1apps.${app}.enable\\2/"
            "s/^([[:space:]]*)${old}[[:space:]]*=[[:space:]]*\\{[[:space:]]*enable[[:space:]]*=[[:space:]]*([a-z]+);[[:space:]]*\\};/\\1apps.${app}.enable = \\2;/"
          ];
          check = "!(v ? ${old}) && v.apps.${builtins.toJSON app}.enable == ${lit s.enable}";
        }
      ];

  # timezone -> timeZone (the lab-wide app settings: every node's time zone,
  # and every app's that takes one). A plain rename, unless both are set.
  timeZone =
    if !(v ? timezone) then
      [ ]
    else if v ? timeZone then
      [
        {
          id = "timezone";
          message = "timezone was renamed to timeZone (the nodes' and the apps' time zone), and vars.nix sets both";
          fix = "keep one: remove timezone, keeping timeZone";
        }
      ]
    else
      [
        {
          id = "timezone";
          message = "timezone was renamed to timeZone (the nodes' and the apps' time zone)";
          fix = "rename timezone to timeZone (same value)";
          sed = "s/^([[:space:]]*)timezone([[:space:]]*=)/\\1timeZone\\2/";
          check =
            "!(v ? timezone) && v ? timeZone"
            + (if lit v.timezone == null then "" else " && v.timeZone == ${lit v.timezone}");
        }
      ];

  # wireguardUsers and nas.users -> users.<name> (the lab's people, once:
  # docs/people.md). Not a plain rename (each person needs an email and a
  # name, which neither list had), so for you: the message spells out the
  # users block to paste, from what vars.nix has (a device's person is its
  # ssoUser, else its own name; an admin is a person with a device in the
  # admin group; the NAS's users join theirs).
  wgUsers = attrs (v.wireguardUsers or { });
  nasUsers = (attrs (v.nas or { })).users or [ ];
  personOf =
    d:
    let
      u = attrs wgUsers.${d};
    in
    u.ssoUser or u.nextcloudUser or d;
  people = builtins.foldl' (acc: p: acc // { ${p} = acc.${p} or [ ]; }) (builtins.foldl' (
    acc: d: acc // { ${personOf d} = acc.${personOf d} or [ ] ++ [ d ]; }
  ) { } (names wgUsers)) nasUsers;
  domain = if builtins.isString (v.domain or null) then v.domain else "example.org";
  # A device's settings, as Nix (the ones it had, but ssoUser).
  deviceText =
    d:
    let
      u = attrs wgUsers.${d};
      keep = builtins.filter (k: k != "ssoUser" && k != "nextcloudUser" && lit u.${k} != null) (names u);
    in
    "vpn.${builtins.toJSON d} = { ${
      builtins.concatStringsSep " " (map (k: "${k} = ${lit u.${k}};") keep)
    } };";
  personText =
    p:
    let
      devices = people.${p};
      admin = builtins.any (d: ((attrs wgUsers.${d}).group or null) == "admin") devices;
    in
    "  ${builtins.toJSON p} = { email = \"${p}@${domain}\"; displayName = \"${p}\";${
        if admin then " admin = true;" else ""
      } ${builtins.concatStringsSep " " (map deviceText devices)} };";
  usersFold =
    if !(v ? wireguardUsers) && nasUsers == [ ] then
      [ ]
    else
      [
        {
          id = "users";
          message = "wireguardUsers and nas.users were folded into users.<name>, the lab's people declared once (each VPN device under its person: users.<name>.vpn.<device>; the NAS's accounts are the users its shares name): ${builtins.concatStringsSep ", " (names people)}";
          fix = "replace wireguardUsers${
            if nasUsers != [ ] then " and nas.users" else ""
          } with this, then put in each person's real email and name (docs/people.md): users = { ${builtins.concatStringsSep " " (map personText (names people))} };";
        }
      ];

  # monitoring.alerts.email.{from,smarthost,username} were replaced by the
  # lab-wide mail (monitoring sends its alert email through it now, like
  # every other app): not a plain rename (smarthost splits into mail.host
  # and mail.port, and mail may already be set), so by hand.
  monitoringAlertsEmail = attrs ((attrs ((attrs (v.monitoring or { })).alerts or { })).email or { });
  oldMonitoringEmailKeys = builtins.filter (k: monitoringAlertsEmail ? ${k}) [
    "from"
    "smarthost"
    "username"
  ];
  monitoringEmail =
    if oldMonitoringEmailKeys == [ ] then
      [ ]
    else
      let
        listed = builtins.concatStringsSep ", " oldMonitoringEmailKeys;
        verb = if builtins.length oldMonitoringEmailKeys == 1 then "was" else "were";
      in
      [
        {
          id = "monitoring.alerts.email";
          message = "monitoring.alerts.email's ${listed} ${verb} replaced by the lab-wide mail (monitoring sends its alert email through mail.host, mail.port, mail.from and mail.user now, its password mail_password)";
          fix = "remove monitoring.alerts.email's ${listed}, set the lab-wide mail (host, from, and user if it needs a login: vars.nix's mail, like every other app's), and move its password to mail_password if it isn't already (nixlab secrets set mail_password)";
        }
      ];

  # Removed, with nothing to rename to: for you.
  removed =
    (
      if isSet (v.nextcloud or null) then
        [
          {
            id = "nextcloud";
            message = "nextcloud = { ... } was removed (v0.34): apps.nextcloud is the catalog's Nextcloud, a new install";
            fix = "back up your files, calendars and contacts with Nextcloud's own tools, remove nextcloud = { ... }, set apps.nextcloud.enable = true, push, and restore them into it (the v0.34 upgrade notes)";
          }
        ]
      else
        [ ]
    )
    ++ concatMap (
      c:
      if isSet clients.${c} && clients.${c} ? secretEnv then
        [
          {
            id = "secretEnv:${c}";
            message = "sso.clients.${c}.secretEnv was removed: the client secret is in the Secret sso-${c} (key client-secret)";
            fix = "remove secretEnv, run nixlab secrets sync, and point the app at that Secret";
          }
        ]
      else
        [ ]
    ) (names clients);
  clients = attrs ((attrs (v.sso or { })).clients or { });
in
nextcloudUser
++ appsNixos
++ proxy "signalProxy" "signal-proxy"
++ proxy "telegramProxy" "telegram-proxy"
++ timeZone
++ usersFold
++ monitoringEmail
++ removed
