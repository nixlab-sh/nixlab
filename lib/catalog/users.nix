# The lab's people (docs/people.md): every person declared once, in
# vars.nix's users.<name>, instead of a list per feature (the VPN's peers,
# the NAS's accounts, single sign-on's identities each had their own):
#
#   users.<name> = {
#     email; displayName;
#     groups ? [ ];   # their groups, as single sign-on gives them to apps
#     admin ? false;  # an admin: the admins group (adminGroup), the web
#                     # UIs' login (adminLogin), admin in apps that map it
#     vpn ? { };      # their VPN devices (WireGuard peers), by name
#   };
#
# This file is the contract: the settings' types (modules/users/options.nix
# makes them vars.nix's), what the rest of nixlab reads of them (the VPN's
# peers: devicesOf; single sign-on's accounts: ssoUsersOf; the NAS's: the
# shares name them), the checks, and the accounts an app makes for them
# (an entry's labSettings.users: lib/catalog/app-settings.nix resolves
# it, sync below writes its shell).
#
# Three rules, for every provider and every app (docs/people.md):
#   - no password in Nix: each one is generated into your secrets (per user
#     and provider, per user and app), or set by you (nixlab secrets set)
#   - removing a user disables their accounts, never deletes them (their
#     data in the apps stays): single sign-on's provider says how, as data
#     (its contract's `users.removed`), and an app's mapping has a disable
#     step (sync below), never a delete
#   - nixlab never manages what a user does in an app (their settings,
#     libraries, the password they changed): only that the account exists,
#     is on or off, and whether it's an admin
{ lib }:

let
  inherit (lib) mkOption types;
  names = import ../helpers/names.nix { inherit lib; };

  # A VPN device: one WireGuard peer (docs/wireguard.md). The same settings
  # the VPN's peers always had, now under their person.
  deviceOptions = {
    ip = mkOption {
      type = types.str;
      description = "The device's VPN address: .2 to .254 of vpn.subnet (the server is .1), one per device.";
    };
    group = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "The device's VPN group: admin, family, friends, guests, or one of vpn.groups. Needed to connect.";
    };
    enabled = mkOption {
      type = types.bool;
      default = false;
      description = "Let the device connect.";
    };
    publicKeySecret = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "alice_wg_public_key";
      description = "The SOPS secret with the device's WireGuard public key (nixlab add-wg-user makes it). Needed to connect.";
    };
    allowedIPs = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "10.0.100.0/24, 192.168.1.250/32";
      description = "What the device's client routes through the VPN (its config's AllowedIPs; docs: WireGuard, Choosing AllowedIPs).";
    };
    description = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "A note on the device.";
    };
  };

  userOptions = {
    email = mkOption {
      type = types.str;
      example = "alice@example.org";
      description = "Their email: what single sign-on gives apps (the email claim), and their account's in the apps that make one.";
    };
    displayName = mkOption {
      type = types.str;
      example = "Alice Smith";
      description = "Their name, as apps show it.";
    };
    groups = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "family" ];
      description = "Their groups, as single sign-on gives them to apps (the groups claim), for the providers that pass groups on (docs/people.md).";
    };
    admin = mkOption {
      type = types.bool;
      default = false;
      description = "An admin: in the admins group single sign-on gives apps, let in by the login in front of the web UIs, and an admin in the apps that make accounts (docs/people.md).";
    };
    vpn = mkOption {
      type = types.attrsOf (types.submodule { options = deviceOptions; });
      default = { };
      example = lib.literalExpression ''{ alice-phone = { ip = "10.0.100.2"; group = "admin"; publicKeySecret = "alice-phone_wg_public_key"; enabled = true; }; }'';
      description = "Their VPN devices (WireGuard peers), by name: each name is the device's own, unique across users (nixlab add-wg-user <device> --user <name> adds one). Docs: WireGuard.";
    };
  };
in
rec {
  # vars.nix's users (modules/users/options.nix).
  option = mkOption {
    type = types.attrsOf (types.submodule { options = userOptions; });
    default = { };
    example = lib.literalExpression ''
      {
        alice = {
          email = "alice@example.org";
          displayName = "Alice";
          admin = true;
        };
        bob = {
          email = "bob@example.org";
          displayName = "Bob";
          groups = [ "family" ];
        };
      }'';
    description = "The lab's people, by name (lowercase letters, digits and -): single sign-on makes their accounts, apps without it get one each where their entry maps it, and the VPN's devices and the NAS's shares name them. Passwords are never here: each is generated into your secrets. Removing a user disables their accounts, never deletes them. Docs: People.";
  };

  # The group single sign-on gives an admin (users.<name>.admin), the one
  # name every provider uses for it.
  adminGroup = "admins";

  # Who a name can't be: a Unix name (the NAS makes an account of it; a
  # Secret's and a secret's name is made of it), not root, and not the name
  # apps give their own local admin (sso.reservedUsers).
  nameErrors =
    reserved: users:
    lib.concatMap (
      n:
      lib.optional (!names.isUnixName n || n == "root")
        "users.${n}: a user's name is lowercase letters, digits and -, starting with a letter (and not root)"
      ++ lib.optional (lib.elem n reserved) "users.${n}: that's the name apps give their local admin (${lib.concatStringsSep ", " reserved}): pick another"
    ) (lib.attrNames users);

  # Every VPN device, by its own name (the VPN's peers, as the VPN always
  # read them): its settings, whose it is (user), and the identity single
  # sign-on gives it (ssoUser: its user's name). Unset settings stay unset
  # (the caller's withoutNulls).
  devicesOf =
    users:
    lib.concatMapAttrs (
      user: u:
      lib.mapAttrs (
        _: dev:
        dev
        // {
          inherit user;
          ssoUser = user;
        }
      ) (u.vpn or { })
    ) users;
  # A device's own path in vars.nix, for messages.
  devicePath = devices: name: "users.${devices.${name}.user}.vpn.${name}";
  # Device names two users both use (each is the VPN's peer name: one
  # each).
  deviceErrors =
    users:
    let
      owners = lib.zipAttrs (
        lib.mapAttrsToList (user: u: lib.mapAttrs (_: _: user) (u.vpn or { })) users
      );
    in
    lib.mapAttrsToList (
      dev: us:
      "users: ${lib.concatStringsSep ", " us} each have a VPN device named \"${dev}\": a device's name is its own (the VPN's peer), give each another"
    ) (lib.filterAttrs (_: us: lib.length us > 1) owners);

  # The users as single sign-on's provider makes their accounts (core/sso's
  # contracts, `users`): their email, name and groups, an admin's with the
  # admins group (adminGroup) - never their VPN devices.
  ssoUsersOf =
    users:
    lib.mapAttrs (_: u: {
      inherit (u) email displayName admin;
      groups = lib.unique ((u.groups or [ ]) ++ lib.optional (u.admin or false) adminGroup);
    }) users;

  # What the selected provider can't do with the users you declared
  # (warnings; its contract's `users`, as data): a provider that doesn't
  # provision users (provisions = false: Dex vouches for VPN devices by
  # address) can't sign in one without a VPN device of their own; one that
  # doesn't pass groups on (carries) ignores theirs. `others`: the titles
  # of the providers that do provision users, for the message.
  providerWarnings =
    {
      provider,
      users,
      others,
    }:
    let
      u = provider.users;
      enabledDevice = x: lib.any (dev: dev.enabled or false) (lib.attrValues (x.vpn or { }));
    in
    lib.optionals (!u.provisions) (
      map (
        n:
        "users.${n}: ${provider.title} (sso.provider) doesn't provision users: it signs in only VPN devices (${u.how}), and ${n} has no enabled one, so ${n} can't sign in. Give them a VPN device (nixlab add-wg-user <device> --user ${n}), or pick a provider that provisions users (${lib.concatStringsSep ", " others})"
      ) (lib.attrNames (lib.filterAttrs (_: x: !enabledDevice x) users))
    )
    ++ lib.optionals (!(lib.elem "groups" u.carries)) (
      map (
        n:
        "users.${n}.groups: ${provider.title} (sso.provider) doesn't pass groups on to apps, so theirs are ignored (docs/people.md lists what each provider passes on)"
      ) (lib.attrNames (lib.filterAttrs (_: x: (x.groups or [ ]) != [ ]) users))
    );

  # --- Accounts in apps without single sign-on ------------------------------
  #
  # An entry that makes an account for each user (labSettings.users,
  # lib/catalog/app-settings.nix: labSettings.users.steps = { create;
  # enable ? ""; disable; }, shell, as data) gets app.users = { people;
  # sync; }:
  #   people  { <name> = { email; displayName; groups; admin; passwordFile;
  #           passwordRef; secret; }; }: the users it makes accounts for
  #           (apps.<name>.users picks some), each with their first
  #           password, generated (the Secret <app>-user-<name>, key
  #           password; the value <app>_user_<name>_password: secretOf)
  #   sync    its shell (a string: settings stay data), run after the
  #           entry sets $nixlab_users_state (a file in the app's own data,
  #           so backups and runtime switches carry it): for each person,
  #           its steps' create (made if missing: never touching an
  #           account that exists), then enable (on again, and admin or
  #           not); then, for every name in the state no longer among the
  #           people, disable - never a delete. Each step runs
  #           with $name, $email, $displayName, $admin ("true" or "false")
  #           and $passwordFile set (disable: $name only), and the shell
  #           the entry wrapped around it (its API's address, its admin's
  #           token).
  secretOf = name: "user-${name}";
  secretKey = "password";
  secretsOf =
    people:
    lib.mapAttrs' (
      n: _:
      lib.nameValuePair (secretOf n) {
        ${secretKey}.generate = 24;
      }
    ) people;

  sync =
    people:
    {
      create,
      enable ? "",
      disable,
    }:
    let
      q = lib.escapeShellArg;
      declared = lib.attrNames people;
    in
    ''
      mkdir -p "$(dirname "$nixlab_users_state")"
      touch "$nixlab_users_state"
      ${lib.concatStrings (
        lib.mapAttrsToList (n: u: ''
          name=${q n}
          email=${q u.email}
          displayName=${q u.displayName}
          admin=${lib.boolToString u.admin}
          passwordFile=${u.passwordFile}
          ${create}
          ${enable}
          grep -qxF "$name" "$nixlab_users_state" || echo "$name" >> "$nixlab_users_state"
        '') people
      )}
      # Accounts made for a user who's no longer declared: disabled, never
      # deleted (their data in the app stays; declared again, they're on
      # again). They stay listed, so this keeps them off.
      for name in $(cat "$nixlab_users_state"); do
        case " ${lib.concatStringsSep " " declared} " in
          *" $name "*) ;;
          *)
            ${disable}
            ;;
        esac
      done
    '';
}
