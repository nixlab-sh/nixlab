# VM test of a host (vars.nix hosts: a Linux machine nixlab doesn't own,
# modules/hosts) on Ubuntu itself: Ubuntu 24.04's cloud image under the
# NixOS test driver (numtide's nix-vm-test, which system-manager's own tests
# use), with the host's system (systemConfigs.ubox: the app's NixOS form,
# lifted) in its Nix store. Checks that:
# - it activates with system-manager on a stock Ubuntu, without errors;
# - the app's unit starts and serves its page, with the app's env;
# - nothing of the machine's own changed (its fstab, hostname, SSH
#   configuration).
# Not here: installing Nix (the image has none; the store is the test
# driver's) and nixlab deploy-host's SSH steps (docs: tested by hand).
{
  inputs,
  pkgs,
  mkTestLab,
  hostLab,
}:

let
  lab = mkTestLab (hostLab { });
  toplevel = lab.systemConfigs.ubox;
  # (With nix-vm-test's own nixpkgs: flake.nix.)
  distros = import "${inputs.nix-vm-test}/lib.nix" {
    inherit (inputs.nix-vm-test.inputs) nixpkgs;
    inherit (pkgs.stdenv.hostPlatform) system;
  };
  hostOwned = "/etc/fstab /etc/hostname /etc/ssh/sshd_config";
in
(distros.ubuntu."24_04" {
  memorySize = 2048;
  extraPathsToRegister = [ toplevel ];
  testScript = ''
    vm.wait_for_unit("multi-user.target")
    before = vm.succeed("sha256sum ${hostOwned}")

    with subtest("system-manager activates the host's system on Ubuntu"):
        vm.succeed("${toplevel}/bin/activate 2>&1 | tee /tmp/activate.log")
        vm.succeed("! grep -F ERROR /tmp/activate.log")

    with subtest("the app runs, with its env"):
        vm.wait_for_unit("greeter.service")
        vm.wait_for_open_port(8080)
        page = vm.succeed("curl -sf http://127.0.0.1:8080/")
        assert "Name: host" in page, page

    with subtest("nothing of the host's own changed"):
        after = vm.succeed("sha256sum ${hostOwned}")
        assert before == after, f"{before} -> {after}"
  '';
}).sandboxed
