# People

Everyone who uses your lab is declared once, in `vars.nix`'s `users`. Every feature that has users reads that one list: [single sign-on](./sso.md) makes their accounts, apps without single sign-on get an account each where nixlab knows how, their [VPN devices](./wireguard.md) are theirs, and the [NAS](./nas.md)'s shares name them.

```nix
# vars.nix
users = {
  alice = {
    email = "alice@example.org";
    displayName = "Alice";
    admin = true;
    vpn.alice-phone = { ip = "10.0.100.2"; group = "admin"; publicKeySecret = "alice-phone_wg_public_key"; enabled = true; };
  };
  bob = {
    email = "bob@example.org";
    displayName = "Bob";
    groups = [ "family" ];
  };
};
```

| Setting | What it is |
|---|---|
| `users.<name>` | Their name: lowercase letters, digits and `-`, starting with a letter. Not `root`, nor the names apps give their own local admin (`admin`, `nixlab`). |
| `email` | Their email: what single sign-on gives apps, and their account's in the apps that make one. |
| `displayName` | Their name, as apps show it. |
| `groups` (default none) | Their groups, as single sign-on passes them on to apps (the providers that pass groups on: below). |
| `admin` (default `false`) | An admin: in the `admins` group single sign-on gives apps, let in by the login in front of the platform's web UIs ([Services](./services.md)), an admin in the apps that make accounts. |
| `vpn.<device>` | Their VPN devices, by name ([VPN Users](./wireguard.md)): `nixlab add-wg-user <device> --user <name>` adds one. A device signs in to single sign-on as its user. |

The [Settings Reference](./options/machines.md#users) lists every setting.

## Three rules

- **No passwords in Nix.** Every password is generated into your secrets, never written in `vars.nix`: one per user for single sign-on's provider, one per user and app for an app that makes accounts (below), one per NAS user. `nixlab secrets get <name>` prints one to give to its person; `nixlab secrets set <name>` sets your own instead.
- **Removing a user disables their accounts, never deletes them.** Take them out of `users` (or out of one app's `apps.<name>.users`) and deploy: their logins are refused everywhere, and their data stays (files, history, settings in the apps). Declared again, they're back, with all of it.
- **nixlab never manages what a user does in an app.** It makes the account, turns it on or off, and makes it an admin or not. Their libraries, settings, and a password they changed are theirs: nixlab doesn't touch them again.

## Single sign-on

`sso.provider` decides how the users become accounts. Each provider says so as data (its contract's `users`, `modules/core/sso/providers/<provider>/contract.nix`), so a new provider declares the same:

| Provider | How it takes your users | Passes on | Removing a user |
|---|---|---|---|
| Authelia (the default) | an account each in its users file, with a generated password (`kubectl -n authelia get secret authelia -o jsonpath='{.data.password-<name>}' \| base64 -d`, natively decrypted to disk) | name, email, groups, admin | left out of its users file: their login is refused; the second factors they registered stay in its database |
| Kanidm | a person each, through its API, with a generated password | name, email, groups, admin | their person expires (Kanidm's own account validity): their login is refused, nothing is deleted |
| Dex | no accounts: it signs in a user's VPN devices, vouched for by address | email | their devices go with them: nothing vouches for them any more |

What a provider can't do is a warning naming the user: with Dex, a user without an enabled VPN device can't sign in at all, and their `groups` aren't passed on. Pick Authelia or Kanidm for people who don't use the VPN.

## Apps without single sign-on

An app whose catalog entry maps `users` (the catalog's Lab-wide column) makes an account for each of them itself, through its own API, the first time it runs and again at every deploy: Jellyfin today. Each account's first password is generated into its own Secret, `<app>-user-<name>`: `nixlab secrets get jellyfin_user_alice_password`. `apps.<name>.users = [ "alice" ];` limits one app to some of them (default: all).

A user no longer declared (or no longer in `apps.<name>.users`) has their account there disabled, never deleted: the app keeps a list of the accounts it made in its own data (so backups and moving between runtimes carry it), and disables each one whose user is gone. A user named like an app's first admin (`firstAdmin.name`) gets no second account there: that account is the first admin's.

An app with single sign-on doesn't need this: its accounts are made at the first sign-in, from what the provider passes on. An app that has neither, or only one account (Uptime Kuma), is yours to set up.

For a catalog entry of your own: `labSettings.users = { native = app: ...; kubernetes = app: ...; };`, the same shape as the other [settings for every app](./configuration.md#settings-for-every-app). `app.users.people` lists the users with their password files, and `app.users.sync { state; create; enable; disable; }` writes the shell that runs your app's own steps for each one, and the disable step for each user gone (`catalog/jellyfin.nix` is the example).

## The lab's git server

With the repository on the lab itself ([Without GitHub](./without-github.md#who-signs-in), `gitServer.enable`), its Forgejo makes an account for each user the same way: admins are Forgejo admins and push to the repository, the others read it. Each first password is `nixlab secrets get nixlab_git_user_<name>_password`; a user no longer declared is disabled there, never deleted.

## The NAS

A share names its users (`nas.shares.<share>.users`, `readOnlyUsers`), each one of `users`. Each gets an account on the NAS, its password `nas_password_<name>` (generated: `nixlab secrets get nas_password_<name>`). Removing a user from every share (or from `users`) removes their NAS account: their files stay, and their login is refused.

## Coming from `wireguardUsers` and `nas.users`

Both were folded into `users`: each VPN device moved under its person (`users.<name>.vpn.<device>`, the device keeping its name, address and keys; a device's old `ssoUser` is its person now), and `nas.users` is gone (the NAS's accounts are the users its shares name). `nixlab doctor` spells out the `users` block to paste, from what your `vars.nix` has: put in each person's real email and name.
