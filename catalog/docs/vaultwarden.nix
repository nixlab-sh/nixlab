# Vaultwarden's prose, merged into catalog/vaultwarden.nix's meta.docs by
# the catalog loader (lib/catalog.nix): never in the entry itself (it's
# hashed into its NixOS image's tag). docs/catalog-entries.md, "Docs for
# your entry".
{
  firstSteps = [
    ''`apps.vaultwarden.enable = true;` brings it up at `https://vaultwarden.<domain>`, reachable only through the VPN by default (`exposure = "vpn"`).''
    ''Sign-ups follow the lab's `signups`: `"closed"` by default (nobody makes an account), `"invite"` (only people an organization invites), or `"open"`. For your first account: `apps.vaultwarden.signups = "open";`, push, sign up, then remove it.''
    "Its email (invitations, verification, hints) is the lab's `mail`, its time zone the lab's `timeZone`: see [Settings for every app](../configuration.md#settings-for-every-app)."
    "Point the Bitwarden apps at it as a self-hosted server. With single sign-on, VPN users sign in through it."
  ];
}
