# The node's disk (nodes.<name>.disk), with LUKS under the LVM volume when
# nodes.<name>.encrypt (only at install: modules/nixos/base/encryption/),
# with os.ownsDisks (modules/os/nixos.nix: nixlab.os.ownsDisks): nixlab
# install partitions and formats it so, and the node mounts it so. Off: no
# layout at all (disko's own module stays imported, with nothing to do),
# the machine's own filesystems from its hardware-configuration.nix.
# The wipe at boot is impermanence's (../impermanence), on this layout.
#
# A module of nixlab's top-level evaluation (modules/top-level.nix): its
# NixOS module, nixlab.modules.nixos.disko.
{
  nixlab.modules.nixos.disko =
    { lib, config, ... }:

    let
      inherit (config.nixlab.top) lab;
      nodeVars = lab.library.nodes.byHostname lab.settings config.networking.hostName;
    in
    {
      config = lib.mkIf config.nixlab.os.ownsDisks {
        # What nixlab install looks for before it erases a disk with
        # partitions on it (lib/cluster/nodes.nix installedMarker): this
        # machine is a node nixlab installed.
        environment.etc.${lib.removePrefix "/etc/" lab.library.nodes.installedMarker}.text = ''
          ${config.networking.hostName}
        '';
        disko.devices = {
          disk = {
            main = {
              type = "disk";
              device = nodeVars.disk;
              content = {
                type = "gpt";
                partitions = {
                  boot = {
                    name = "boot";
                    size = "1M";
                    type = "EF02";
                  };
                  ESP = {
                    name = "ESP";
                    size = nodeVars.espSize or "500M";
                    type = "EF00";
                    content = {
                      type = "filesystem";
                      format = "vfat";
                      mountpoint = "/boot";
                      mountOptions = [
                        "fmask=0022"
                        "dmask=0022"
                        "codepage=437"
                        "iocharset=iso8859-1"
                        "shortname=mixed"
                        "errors=remount-ro"
                      ];
                    };
                  };

                  root = {
                    name = "root";
                    size = "100%";
                    content =
                      let
                        pv = {
                          type = "lvm_pv";
                          vg = "root_vg";
                        };
                      in
                      if nodeVars.encrypt then
                        {
                          type = "luks";
                          name = "crypted";
                          # The recovery passphrase (secrets.yaml), only while
                          # installing: nixlab install puts it there.
                          passwordFile = "/tmp/disk.key";
                          settings.allowDiscards = true;
                          content = pv;
                        }
                      else
                        pv;
                  };
                };
              };
            };
          };
          lvm_vg = {
            root_vg = {
              type = "lvm_vg";
              lvs = {
                root = {
                  size = "100%FREE";
                  content = {
                    type = "btrfs";
                    extraArgs = [ "-f" ];
                    subvolumes = {
                      "/root" = {
                        mountpoint = "/";
                      };
                      "/persist" = {
                        mountOptions = [
                          "subvol=persist"
                          "noatime"
                        ];
                        mountpoint = "/persist";
                      };
                      "/nix" = {
                        mountOptions = [
                          "subvol=nix"
                          "noatime"
                        ];
                        mountpoint = "/nix";
                      };
                    };
                  };
                };
              };
            };
          };
        };
      };
    };
}
