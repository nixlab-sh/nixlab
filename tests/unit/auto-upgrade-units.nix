# `nixlab upgrade` reads how a node upgrades from its units: a
# nixos-upgrade.service only where the nightly upgrade runs. With
# autoUpgrade off, or continuous (comin), there's none: a stray one (no
# ExecStart, "bad unit file setting") made the tool start it, report
# success and change nothing (found on real hardware, in nixlab try's
# chapter 3).
{
  mkTestLab,
  expect,
  is,
}:

let
  servicesOf =
    autoUpgrade:
    (mkTestLab {
      overrides = {
        inherit autoUpgrade;
        monitoring.enable = true;
      };
    }).nixosConfigurations.tmaster.config.systemd.services;
in
{
  auto-upgrade-units = expect "auto-upgrade-units" [
    (is (
      (servicesOf { enable = true; }) ? nixos-upgrade
    ) "nightly: the node has its nixos-upgrade.service")
    (is (
      !((servicesOf { enable = false; }) ? nixos-upgrade)
    ) "autoUpgrade off: no nixos-upgrade.service")
    (is (
      !(
        (servicesOf {
          enable = true;
          mode = "continuous";
        })
          ? nixos-upgrade
      )
    ) "continuous (comin): no nixos-upgrade.service")
  ];
}
