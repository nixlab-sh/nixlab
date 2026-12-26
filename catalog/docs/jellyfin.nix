# Jellyfin's prose, merged into catalog/jellyfin.nix's meta.docs by the
# catalog loader (lib/catalog.nix): never in the entry itself (it's hashed
# into its NixOS image's tag). docs/catalog-entries.md, "Docs for your
# entry".
{
  firstSteps = [
    "`apps.jellyfin.enable = true;` brings it up at `https://jellyfin.<domain>`."
    "Sign in as its first admin (the lab's `firstAdmin.name`, `admin` by default), made at its first start: get its password with `nixlab secrets get jellyfin_admin_account_password`."
    "Add your libraries from its settings: nixlab doesn't configure Jellyfin itself, only runs it (its time zone is the lab's `timeZone`)."
  ];
}
