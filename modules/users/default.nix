# The lab's people (users.<name>, docs/people.md): declared once, read by
# every feature that has users - single sign-on's provider makes their
# accounts (modules/core/sso, each provider's contract `users`), the VPN's
# devices are theirs (users.<name>.vpn), the NAS's shares name them, and
# an app without single sign-on makes an account for each where its entry
# maps it (labSettings.users). Their contract is lib/catalog/users.nix;
# this folder is what vars.nix sees of them, as a module of nixlab's
# top-level evaluation (modules/top-level.nix; docs/architecture-direction.md,
# step F): options.nix contributes users to nixlab.modules.vars.users.
{ lib }:

{
  topLevelModules = [ ./options.nix ];
}
