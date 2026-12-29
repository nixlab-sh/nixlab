# VM test of a host (vars.nix hosts: a Linux machine nixlab doesn't own,
# modules/hosts) on a stock distribution: its cloud image under the NixOS
# test driver (numtide's nix-vm-test, which system-manager's own tests use),
# with the host's system (systemConfigs.ubox) in its Nix store; distro picks
# which (tests/vm/default.nix runs it on Ubuntu and on Debian). Checks that:
# - it activates with system-manager, without errors;
# - an app's NixOS form runs, its env from a Secret decrypted there with
#   the host's own age key (sops-nix, installed by a unit);
# - an app's image runs under Podman (the image loaded by hand: the VM has
#   no internet);
# - its per-app backup reaches the S3 target (rclone, on the host itself);
# - the nightly upgrade's timer is there, and an upgrade that can't build
#   (no Nix in the image) leaves the running system as it was;
# - nothing of the machine's own changed (its fstab, hostname, SSH
#   configuration).
# Not here: installing Nix and nixlab deploy-host's SSH steps (docs).
{
  inputs,
  pkgs,
  lib,
  mkVmLab,
  hostApp,
  nativeSingle,
  soloMaster,
  images,
  distro,
}:

let
  paths = import ../../modules/hosts/paths.nix;
  inherit (images.vm-native-app) whoami;
  s3 = "127.0.0.1:9000";
  lab = mkVmLab {
    overrides = nativeSingle // {
      hosts.ubox = {
        hostname = "ubox";
        address = "192.168.1.3";
      };
      backups = {
        target = "s3://homelab-backup@us-east-1/apps";
        s3Endpoint = "http://${s3}";
        apps.enable = true;
      };
    };
    replace.nodes.tmaster = soloMaster "192.168.1.2";
    extraAppModules = [
      # Its name from a Secret the VM tests have (vm-secret's).
      (hostApp {
        namespace = "vm-secret";
        env = { };
        secretEnv.WHOAMI_NAME = {
          secret = "sso-vm-secret";
          key = "client-secret";
        };
      })
      (hostApp {
        name = "boxed";
        port = 8081;
        nixos = null;
        image = whoami.ref;
        env.WHOAMI_PORT_NUMBER = "8081";
        volumes = { };
      })
    ];
  };
  toplevel = lab.systemConfigs.ubox;
  # (With nix-vm-test's own nixpkgs: flake.nix.)
  distros = import "${inputs.nix-vm-test}/lib.nix" {
    inherit (inputs.nix-vm-test.inputs) nixpkgs;
    inherit (pkgs.stdenv.hostPlatform) system;
  };
  ageKey = ../vm/age-key.txt;
  hostOwned = "/etc/fstab /etc/hostname /etc/ssh/sshd_config";
  curl = "${pkgs.curl}/bin/curl -sf --max-time 10";
in
(lib.getAttrFromPath distro distros {
  memorySize = 3072;
  diskSize = "+4G";
  extraPathsToRegister = [
    toplevel
    whoami
    pkgs.rclone
    pkgs.curl
    ageKey
  ];
  testScript = ''
    vm.wait_for_unit("multi-user.target")
    before = vm.succeed("sha256sum ${hostOwned}")

    with subtest("the host's own age key, and the S3 target"):
        vm.succeed("install -D -m 0400 ${ageKey} ${paths.ageKey}")
        vm.succeed("mkdir -p /srv/s3/homelab-backup")
        vm.succeed(
            "systemd-run --unit=s3 ${pkgs.rclone}/bin/rclone serve s3 --addr ${s3}"
            " --auth-key minio-admin,minio-admin-secret --auth-key volsync-test,volsync-test-secret /srv/s3"
        )
        vm.wait_for_open_port(9000)

    with subtest("system-manager activates the host's system"):
        vm.succeed("${toplevel}/bin/activate 2>&1 | tee /tmp/activate.log")
        vm.succeed("! grep -F ERROR /tmp/activate.log")

    with subtest("the app runs, its env from a Secret decrypted with the host's key"):
        vm.wait_for_unit("greeter.service")
        vm.wait_for_open_port(8080)
        page = vm.succeed("${curl} http://127.0.0.1:8080/")
        assert "Name: vm-sso-client-secret-5f1e2d" in page, page

    with subtest("an app's image runs under Podman"):
        vm.succeed("/run/system-manager/sw/bin/podman load -i ${whoami}")
        vm.succeed("systemctl restart podman-boxed.service")
        vm.wait_for_open_port(8081)
        vm.succeed("${curl} http://127.0.0.1:8081/ | grep -q Hostname")

    with subtest("its per-app backup reaches the S3 target"):
        # (Something to back up: whoami keeps nothing itself. Its state
        # directory, as a DynamicUser's.)
        vm.succeed("echo kept > /var/lib/private/greeter/marker")
        rc, _ = vm.execute("systemctl start nixlab-backup-greeter.service")
        if rc != 0:
            print(vm.execute("journalctl -u nixlab-backup-greeter.service --no-pager | tail -60")[1])
            raise Exception("the backup failed (its journal above)")
        vm.succeed("find /srv/s3/homelab-backup -path '*/snapshots/*' -type f | grep -q .")
        vm.wait_for_unit("greeter.service")

    with subtest("the nightly upgrade: a failed one leaves the system as it was"):
        vm.succeed("systemctl is-active nixlab-upgrade.timer")
        vm.fail("systemctl start nixlab-upgrade.service")
        vm.succeed("${curl} http://127.0.0.1:8080/ | grep -q vm-sso-client-secret-5f1e2d")

    with subtest("nothing of the host's own changed"):
        after = vm.succeed("sha256sum ${hostOwned}")
        assert before == after, f"{before} -> {after}"
  '';
}).sandboxed
