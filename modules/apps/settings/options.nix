# The lab-wide app settings, as vars.nix sees them: a module of nixlab's
# top-level evaluation (modules/top-level.nix), contributing them to
# nixlab.modules.vars.appSettings, which modules/vars/options.nix imports
# with every other feature's (nixlab.core.top). Their types and defaults
# are the contract's (lib/catalog/app-settings.nix labOptions, through the
# shared library: nixlab.catalog.appSettings), not repeated here.
{
  nixlab.modules.vars.appSettings =
    { lib, ... }:
    {
      options = lib.nixlab.catalog.appSettings.labOptions;
    };
}
