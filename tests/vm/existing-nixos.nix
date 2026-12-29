# NixOS VM test of nixlab inside a NixOS machine it didn't install
# (os.ownsDisks and os.wipesOnBoot off: modules/os/). A plain NixOS VM, its
# root an ordinary ext4 filesystem (no disko layout, no /persist of its
# own), takes the lab's node as one NixOS module, nixosModules.tmaster,
# the way a flake of your own does (docs/coming-from-nixos.md, "Use nixlab
# inside your existing flake or machine"): no specialArgs, no
# hardware-configuration.nix of the lab's. It runs a native app (whoami
# under Podman, with a volume) behind Caddy. Checks that the app answers,
# that its data is a plain directory at its usual path (no bind mount, no
# /persist mount), and that after a reboot the machine's own files, its
# machine-id and the app's data are all still there: nothing repartitioned,
# nothing wiped.
{
  pkgs,
  images,
  mkVmLab,
  mkVmTest,
  nativeSingle,
  whoamiNative,
}:

let
  whoamiImage = images.vm-native-app.whoami;
  lab = mkVmLab {
    overrides = nativeSingle // {
      os = {
        ownsDisks = false;
        wipesOnBoot = false;
      };
    };
    # No disk: nixlab never installs this machine.
    replace.nodes.tmaster = {
      hostname = "tmaster";
      master = true;
      address = "192.168.1.1";
    };
    extraAppModules = [
      (whoamiNative {
        volumes.data = {
          size = "1Gi";
          native = "/data";
        };
      })
    ];
  };
  host = "whoami.yourdomain.example.com";
  dataDir = "/var/lib/nixlab/whoami/data";
in
# (No lab: the node gets nixlab's module arguments from nixosModules
# itself, as _module.args, not from the test's specialArgs.)
mkVmTest {
  name = "nixlab-existing-nixos";
  node = {
    imports = [ lab.nixosModules.tmaster ];
    virtualisation = {
      memorySize = 2048;
      cores = 2;
    };
    virtualisation.oci-containers.containers.whoami.imageFile = whoamiImage;
    environment.systemPackages = [ pkgs.curl ];
    # The age key (the VM tests' published one, vm/secrets.yaml is
    # encrypted to it) where nixlab reads it, before sops-nix decrypts
    # anything: what you put on a machine you add nixlab to. /persist is a
    # plain directory on the root here.
    system.activationScripts = {
      vmTestAgeKey.text = ''
        install -D -m 0400 ${../vm/age-key.txt} /persist/etc/sops-nix/keys.txt
      '';
      setupSecrets.deps = [ "vmTestAgeKey" ];
      setupSecretsForUsers.deps = [ "vmTestAgeKey" ];
    };
  };

  subtests = [
    {
      name = "the app comes up on the machine's own filesystems";
      steps = [
        {
          waitForUnit = "multi-user.target";
          timeout = 600;
        }
        {
          desc = "the root is the machine's own ext4, no btrfs layout of nixlab's, no /persist mount";
          succeed = "[ \"$(findmnt -no FSTYPE /)\" = ext4 ] && ! findmnt /persist && [ -d /persist/etc/sops-nix ]";
        }
        {
          desc = "nixlab's marker for machines it installed isn't here";
          fail = "test -e /etc/nixlab/installed";
        }
        {
          waitForUnit = "podman-whoami.service";
          timeout = 300;
        }
        {
          waitForUnit = "caddy.service";
          timeout = 300;
        }
        {
          desc = "the app answers through the gateway";
          waitUntil = "curl -sSk --max-time 10 --resolve ${host}:443:127.0.0.1 https://${host}/ | grep -c '^Hostname:' >/dev/null";
          timeout = 180;
        }
        {
          desc = "its data is a plain directory at its usual path, nothing mounted over it or over the machine's own state";
          succeed = "[ -d ${dataDir} ] && ! findmnt ${dataDir} && ! findmnt /var/log && ! findmnt /var/lib/containers";
        }
        {
          desc = "sshd keeps its host keys where NixOS has them";
          succeed = "[ -s /etc/ssh/ssh_host_ed25519_key ] && [ ! -e /persist/etc/ssh/ssh_host_ed25519_key ]";
        }
      ];
    }
    {
      name = "a reboot wipes nothing";
      steps = [
        {
          succeed = "echo kept > ${dataDir}/nixlab-test-marker && echo mine > /root/mine && cat /etc/machine-id > /root/machine-id && cp /etc/ssh/ssh_host_ed25519_key.pub /root/host-key.pub && sync";
        }
        { shutdown = true; }
        { start = true; }
        {
          waitForUnit = "podman-whoami.service";
          timeout = 600;
        }
        {
          desc = "the app's data";
          succeed = "grep -x kept ${dataDir}/nixlab-test-marker";
        }
        {
          desc = "the machine's own files on its root, its machine-id and its SSH host key";
          succeed = "grep -x mine /root/mine && cmp /root/machine-id /etc/machine-id && cmp /root/host-key.pub /etc/ssh/ssh_host_ed25519_key.pub";
        }
        {
          desc = "the app answers again";
          waitUntil = "curl -sSk --max-time 10 --resolve ${host}:443:127.0.0.1 https://${host}/ | grep -c '^Hostname:' >/dev/null";
          timeout = 180;
        }
      ];
    }
  ];

  onFailure = [
    "systemctl status podman-whoami caddy --no-pager | tail -30; findmnt; journalctl -b -u caddy --no-pager | tail -20"
  ];
}
