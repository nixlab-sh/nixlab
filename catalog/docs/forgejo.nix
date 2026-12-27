# Forgejo's prose, merged into catalog/forgejo.nix's meta.docs by the
# catalog loader (lib/catalog.nix): never in the entry itself (it's hashed
# into its NixOS image's tag). docs/catalog-entries.md, "Docs for your
# entry".
{
  firstSteps = [
    "`apps.forgejo.enable = true;` brings it up at `https://forgejo.<domain>`."
    "Sign in as its first admin (the lab's `firstAdmin.name`, `nixlab` by default): get its password with `nixlab secrets get forgejo_admin_account_password`. Sign-ups follow the lab's `signups` (`\"closed\"` by default, or `\"open\"`: it has no invitations); closed, single sign-on still lets VPN users in."
    "Its email is the lab's `mail` (password resets, notifications), its time zone the lab's `timeZone`: see [Settings for every app](../configuration.md#settings-for-every-app)."
    "List repositories to mirror in `apps.forgejo.mirrors`: it creates and keeps them in sync hourly, owned by its first admin."
  ];
}
