# The lab's network stack, as vars.nix sees it: a module of nixlab's
# top-level evaluation (modules/top-level.nix), contributing this setting
# to nixlab.modules.vars.network, which modules/vars/options.nix imports
# with every other feature's (nixlab.core.top) - not by this file's name.
# So the whole aspect - every stack's own nixidy app
# (stacks/<stack>/<stack>-app.nix: nixlab.modules.nixidy.network) and
# this setting - stays in one folder (docs/architecture-direction.md, "One
# folder per feature", step F). A section (like every other multi-setting
# option in options.nix): takes only the setting below, any other one is
# a mistake, not silently ignored. `nixlab` is still the vars
# evaluation's own argument (the shared library: nixlab.core's stacks),
# until that evaluation moves into the top-level one too.
{
  nixlab.modules.vars.network =
    {
      lib,
      ...
    }:

    let
      # The shared library: the settings evaluation's own `lib`
      # (lib.nixlab: modules/vars/default.nix), not a module argument.
      inherit (lib) nixlab;
      inherit (lib) mkOption types;
    in
    {
      options.network = mkOption {
        type = types.submodule {
          options = {
            stack = mkOption {
              # k8s/backends/network's stacks.
              type = types.enum (lib.attrNames nixlab.core.network.stacks);
              default = "flannel";
              description = "The network stack: flannel with MetalLB, or Cilium (eBPF: replaces kube-proxy, enforces network policy, gives services their addresses itself; needs the first master's address). See modules/k8s/backends/network/.";
            };
          };
        };
        default = { };
        description = "The pod network and how services get LAN addresses.";
      };
    };
}
