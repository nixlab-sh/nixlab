# What the lab's git server asks of the rest of the lab, with
# gitServer.enable, on whichever runtime the lab has (its Secrets are made by
# `nixlab secrets`, and by the check's `secrets sync --generated-only`, from
# the same declarations as every app's):
# - its generated Secrets, as a catalog app's (nixlab.appSecrets, namespace
#   and app ./default.nix's `app`): each of the lab's users' first password
#   (lib/catalog/users.nix secretsOf: nixlab-git-user-<name>) and, with
#   gitServer.renovate, Renovate's account's (nixlab-git-renovate);
# - with single sign-on (./default.nix ssoOn), its OIDC client, registered
#   with the lab's provider like a catalog app's (nixlab.sso.clients; its
#   secret the Secret sso-nixlab-git).
# ./native.nix reads them on the node (sops-nix).
#
# A module of nixlab's top-level evaluation (modules/top-level.nix): its
# nixidy module, nixlab.modules.nixidy.gitServer, self-gated.
{
  nixlab.modules.nixidy.gitServer =
    { lib, config, ... }:

    let
      inherit (config.nixlab.top) lab;
      vars = lab.settings;
      inherit (vars._nixlab) derived;
      nixlab = lab.library;
      gs = import ./. { inherit lib; };
      cfg = vars.gitServer;
      secrets = gs.secretsOf nixlab vars;
      d = gs.settingsOf nixlab vars;
    in
    {
      config = lib.mkIf cfg.enable {
        nixlab.appSecrets = lib.mapAttrs' (
          secret: keys:
          lib.nameValuePair (nixlab.catalog.secrets.secretName gs.app secret) {
            namespace = gs.app;
            keys = nixlab.catalog.secrets.keysOf gs.app secret keys;
          }
        ) secrets;
        nixlab.sso.clients = lib.optionalAttrs (gs.ssoOn nixlab derived) {
          ${gs.app} = {
            namespace = gs.app;
            redirectURIs = [ "https://${d.webHost}${gs.ssoRedirectPath}" ];
          };
        };
      };
    };
}
