# What the native apps module's parts (and common.nix) take, from a NixOS
# evaluation's own module arguments and the top-level configuration it
# reads the lab from (nixlab.top): the shared library (nativeState, nodes,
# handover, cron), this machine, the render's native apps and handovers,
# the settings. A node's (./default.nix) and a host's
# (modules/hosts/system-manager.nix) put them together the same way here.
moduleArgs@{ config, ... }:

let
  inherit (config.nixlab.top) lab;
in
moduleArgs
// {
  nixlab = lab.library;
  hostname = config.networking.hostName;
  nixidyEnv.config = lab.render;
  userVars = lab.settings;
  inherit (lab.settings._nixlab) derived;
  inherit (lab) secretsDir;
}
