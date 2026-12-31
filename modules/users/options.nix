# The lab's people, as vars.nix sees them: a module of nixlab's top-level
# evaluation (modules/top-level.nix), contributing users to
# nixlab.modules.vars.users, which modules/vars/options.nix imports with
# every other feature's (nixlab.core.top). Their type is the contract's
# (lib/catalog/users.nix option, through the shared library:
# nixlab.catalog.users), not repeated here.
{
  nixlab.modules.vars.users =
    { lib, ... }:
    {
      options.users = lib.nixlab.catalog.users.option;
    };
}
