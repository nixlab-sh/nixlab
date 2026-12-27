# Settings for every app (mail, signups, timeZone, firstAdmin; docs/
# configuration.md, "Settings for every app"): their contract is
# lib/catalog/app-settings.nix (the catalog's machinery renders each
# entry's labSettings with it, natively and on Kubernetes); this folder is
# what vars.nix sees of them, as a module of nixlab's top-level evaluation
# (modules/top-level.nix; docs/architecture-direction.md, step F):
# options.nix contributes the lab-wide settings to nixlab.modules.vars.
# appSettings. (Each app's own, apps.<name>.<setting>, are among every
# app's settings: modules/vars/options.nix's appOptions, from the same
# contract.)
{ lib }:

{
  topLevelModules = [ ./options.nix ];
}
