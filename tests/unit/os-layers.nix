# The layers of a node's OS nixlab owns (modules/os/: os.ownsDisks,
# os.wipesOnBoot, and each node's own). On (a machine nixlab installs):
# nixlab's disk layout, GRUB on it, the wipe at boot and /persist. Off (a
# NixOS machine you already have): none of them, every path nixlab keeps a
# plain path where it is (an app's data at the same path), and the lab's
# nixosModules.<name> goes into a NixOS configuration of your own, warning
# while a layer is still on.
{
  expect,
  is,
  lib,
  inputs,
  labs,
  master,
  mkTestLab,
  s3AppBackups,
  variants,
  whoamiNative,
}:

let
  off = {
    ownsDisks = false;
    wipesOnBoot = false;
  };
  on = master labs.default;
  offLab = mkTestLab { overrides.os = off; };
  o = master offLab;
  persisted = c: map (d: d.directory or d) (c.environment.persistence."/persist".directories or [ ]);
  hostKeys = c: lib.sort lib.lessThan (map (k: k.path) c.services.openssh.hostKeys);

  # Natively, whoami with its data (a volume) on node, its per-app backups
  # on (what hands it over when it moves): on tmaster, or moved to tworker
  # (tmaster then keeps its data for the hand-over: its retire step).
  nativeLab =
    layers: node:
    mkTestLab (
      lib.recursiveUpdate variants.no-kubernetes-multi {
        overrides = {
          backups = s3AppBackups;
          os = layers;
        };
        extraAppModules = [
          (whoamiNative {
            inherit node;
            volumes.data = {
              size = "1Gi";
              native = "/data";
            };
          })
        ];
      }
    );
  dataDir = "/var/lib/nixlab/whoami/data";
  volumesOf = c: c.virtualisation.oci-containers.containers.whoami.volumes;
  retireScript = c: c.systemd.services.nixlab-handover-retire-whoami.script;

  # The lab's node as one NixOS module, in a NixOS configuration of your
  # own (no hardware-configuration.nix of the lab's); specialArgs: yours.
  yours =
    layers: specialArgs:
    (inputs.nixpkgs.lib.nixosSystem {
      inherit specialArgs;
      modules = [ (mkTestLab { overrides.os = layers; }).nixosModules.tmaster ];
    }).config;
  ownWarnings =
    c:
    lib.filter (lib.hasPrefix "nixlab: os.") c.warnings
    ++ lib.filter (lib.hasPrefix "nixlab: nodes.") c.warnings;
in
{
  os-layers = expect "os-layers" [
    (is (
      on.nixlab.os.ownsDisks
      && on.nixlab.os.wipesOnBoot
      && on.disko.devices.disk ? main
      && on.boot.loader.grub.efiSupport
      && on.environment.etc ? "nixlab/installed"
    ) "on by default: nixlab's disk layout, GRUB on it, the marker nixlab install looks for")
    (is (
      on.boot.initrd.systemd.services ? rollback
      && lib.elem "/var/lib/rancher/k3s" (persisted on)
      && on.fileSystems."/persist".neededForBoot
      && on.nixlab.persist.root == "/persist"
      &&
        hostKeys on == [
          "/persist/etc/ssh/ssh_host_ed25519_key"
          "/persist/etc/ssh/ssh_host_rsa_key"
        ]
    ) "on by default: the wipe at boot, what's kept bind-mounted from /persist, sshd's host keys there")
    (is (
      offLab.errors == [ ]
    ) "off: a lab without them is fine (${lib.concatStringsSep "; " offLab.errors})")
    (is (
      !o.nixlab.os.ownsDisks
      && o.disko.devices.disk == { }
      && !o.boot.loader.grub.efiSupport
      && !o.boot.loader.efi.canTouchEfiVariables
      && !(o.environment.etc ? "nixlab/installed")
    ) "off: no disk layout, no boot loader of nixlab's (the machine's own stays), no marker")
    (is (
      !o.nixlab.os.wipesOnBoot
      && !(o.boot.initrd.systemd.services ? rollback)
      && o.environment.persistence == { }
      && !(o.fileSystems ? "/persist")
      && o.nixlab.persist.root == ""
    ) "off: nothing wiped, nothing bind-mounted over the machine's own paths")
    (is (
      o.nixlab.persist.directories ? "/var/lib/rancher/k3s"
      && o.nixlab.persist.files ? "/etc/machine-id"
      && o.nixlab.persist.directories == on.nixlab.persist.directories
    ) "off: the paths nixlab keeps are the same paths (nixlab.persist, plain paths now)")
    (is (
      hostKeys o == [
        "/etc/ssh/ssh_host_ed25519_key"
        "/etc/ssh/ssh_host_rsa_key"
      ]
    ) "off: sshd keeps the machine's own host keys (NixOS's paths)")
    (
      let
        c = master (nativeLab { } "tmaster");
        c' = master (nativeLab off "tmaster");
      in
      is
        (
          lib.elem "${dataDir}:/data" (volumesOf c)
          && lib.elem "${dataDir}:/data" (volumesOf c')
          && lib.elem dataDir (persisted c)
          && c'.nixlab.persist.directories ? ${dataDir}
          && c'.environment.persistence == { }
        )
        "an app's data is at the same path either way: kept in /persist with the wipe, a plain path without"
    )
    (
      let
        c = master (nativeLab { } "tworker");
        c' = master (nativeLab off "tworker");
      in
      is
        (
          lib.hasInfix "/persist${dataDir}" (retireScript c)
          && lib.hasInfix dataDir (retireScript c')
          && !lib.hasInfix "/persist${dataDir}" (retireScript c')
        )
        "a moved app's data, handed over from where it's kept: /persist with the wipe, its own path without"
    )
    (
      let
        lab = mkTestLab { overrides.nodes.tworker = off; };
        w = lab.nixosConfigurations.tworker.config;
      in
      is (
        (master lab).disko.devices.disk ? main
        && (master lab).environment.persistence != { }
        && w.disko.devices.disk == { }
        && w.environment.persistence == { }
      ) "per node: nodes.<name>.ownsDisks/wipesOnBoot over the lab's"
    )
    (
      let
        c = master (mkTestLab {
          overrides.os.wipesOnBoot = false;
        });
      in
      is (
        c.disko.devices.disk ? main
        && c.boot.loader.grub.efiSupport
        && !(c.boot.initrd.systemd.services ? rollback)
        && c.environment.persistence == { }
      ) "the wipe alone off: nixlab's disk layout, nothing wiped"
    )
    (is (lib.any (lib.hasInfix "wipesOnBoot needs ownsDisks")
      (mkTestLab { overrides.os.ownsDisks = false; }).errors
    ) "refused: the wipe without nixlab's disk layout")
    (is (lib.any (lib.hasInfix "encrypt needs ownsDisks")
      (mkTestLab {
        overrides = {
          os = off;
          nodes.tmaster.encrypt = true;
        };
      }).errors
    ) "refused: encrypting a disk nixlab doesn't partition")
    (is (lib.any (lib.hasInfix "nodes.tmaster: give it a disk")
      (mkTestLab { overrides.nodes.tmaster.disk = null; }).errors
    ) "refused: no disk, with nixlab partitioning it")
    (is (
      offLab.errors == [ ] && (mkTestLab { overrides.nodes.tmaster.disk = null; }).errors != [ ]
    ) "a disk is needed only while nixlab owns it")
    (
      let
        m = labs.default.top.config.nixlab.modules;
      in
      is
        (
          m.nixos ? os
          && m.nixos ? disko
          && m.nixos ? impermanence
          && m.vars ? os
          && !lib.hasInfix "./disko" (builtins.readFile ../../modules/nixos/base/configuration.nix)
          && !lib.hasInfix "./impermanence" (builtins.readFile ../../modules/nixos/base/configuration.nix)
        )
        "step F: the OS layers are modules of the top-level evaluation (nixlab.modules.{vars,nixos}), not configuration.nix's imports"
    )
  ];

  os-layers-own-flake = expect "os-layers-own-flake" [
    (
      let
        c = yours off { };
      in
      is
        (
          c.nixlab.os.imported
          && ownWarnings c == [ ]
          && c.disko.devices.disk == { }
          && c.environment.persistence == { }
          && c.users.users.ci.isNormalUser
          && c.networking.hostName == "tmaster"
        )
        "nixosModules.<name>, both layers off: no warning, no disk layout or wipe, the node's users and name"
    )
    (
      let
        c = yours off { };
      in
      is (
        !lib.elem "kvm-intel" c.boot.kernelModules
        && lib.elem "kvm-intel" (master offLab).boot.kernelModules
      ) "nixosModules.<name> leaves the lab's hardware-configuration.nix out (yours has the machine's)"
    )
    (
      let
        w = ownWarnings (yours { } { });
      in
      is (
        lib.length w == 2
        && lib.any (lib.hasInfix "ownsDisks is on") w
        && lib.any (lib.hasInfix "wipesOnBoot is on") w
      ) "nixosModules.<name> with the layers still on: a warning for each"
    )
    (
      let
        # Yours, with names nixlab's modules used to take as arguments:
        # nothing of nixlab's reads them any more (it reads nixlab.top).
        c = yours off {
          username = "someone";
          hostname = "elsewhere";
          nixlab = { };
        };
      in
      is
        (c.networking.hostName == "tmaster" && c.users.users.ci.isNormalUser && !(c.users.users ? someone))
        "nixosModules.<name>: specialArgs of yours (even username, hostname, nixlab) don't reach it: the node keeps its name and its user"
    )
  ];
}
