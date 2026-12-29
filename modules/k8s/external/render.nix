# What the render needs from your own cluster that only the render knows
# (kubernetes.external): an app delivering SOPS-encrypted Secrets
# (sopsDecrypt: platform/core/secrets.nix) needs your GitOps controller to
# decrypt them (capabilities.nix: secrets), refused until
# kubernetes.external.sops says it does. (Each route's level, the other
# one, is the exposure check's: modules/vars/derived/network.nix.)
#
# A module of nixlab's top-level evaluation (modules/top-level.nix): its
# nixidy module, nixlab.modules.nixidy.external.
{
  nixlab.modules.nixidy.external =
    { lib, config, ... }:

    let
      inherit (config.nixlab.top) lab;
      vars = lab.settings._nixlab.derived;
      inherit (lab.library.core.external.capabilities) secrets;
    in
    {
      nixidy.applicationImports = lib.optional (vars.external != null) (
        { name, config, ... }:
        {
          assertions = [
            {
              assertion = !config.sopsDecrypt || vars.external.sops;
              message = "nixlab: ${name} delivers SOPS-encrypted Secrets, which needs ${secrets.title} (${secrets.what}): set ${secrets.setting} = true once your ${vars.gitopsEngine} does, and its apps can run";
            }
          ];
        }
      );
    };
}
