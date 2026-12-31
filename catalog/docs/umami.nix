# Umami's prose, merged into catalog/umami.nix's meta.docs by the catalog
# loader (lib/catalog.nix): never in the entry itself (it's hashed into its
# NixOS image's tag). docs/catalog-entries.md, "Docs for your entry".
{
  firstSteps = [
    "`apps.umami.enable = true;` brings it up at `https://umami.<domain>`."
    ''Sign in with "admin" and the password "umami": it asks you to replace it before you can continue (required since Umami 3.5.0).''
    "Add a website from its dashboard, then put its tracking script on your own pages: [umami.is/docs](https://umami.is/docs)."
  ];
}
