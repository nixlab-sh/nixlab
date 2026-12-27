# NixOS VM test of the lab-hosted repository (gitServer.enable,
# modules/core/git-server): no GitHub, the lab's repository on its own
# master. A laptop on the LAN pushes to it over SSH (git@<master>:lab.git,
# with the admin's key, clusterSshKey) and the master deploys main from it
# continuously (comin, autoUpgrade.mode = "continuous", reading
# gitRepository: the repository's read-only HTTP address). Machines are
# numbered by name: laptop .1, tmaster .2. Checks that:
# - a valid push is taken: the check passes, the Secrets it generated are
#   committed on top (git pull gets them), the render lands in
#   renderedBranch (readable over HTTP from the LAN), and the node deploys
#   that commit;
# - a push whose check fails is refused, and so is one whose check takes
#   longer than gitServer.check.timeoutMinutes: main stays, the node stays
#   on what it deployed;
# - renderedBranch can't be pushed, nor main deleted;
# - the git user runs git's commands only, no shell.
# The check itself is a stand-in (modules.gitServer.check): the real one
# renders the lab and evaluates every node, which needs the lab's flake
# inputs (nixpkgs, nixlab), not in a VM; the hooks around it (the niced,
# timed-out run, the refusal, the publishing) are the real ones, and the
# real check's steps are unit-tested (tests/unit/git-server.nix). Likewise
# the pushed "lab" is a flake whose nixosConfigurations.tmaster is a tiny
# stand-in system (its switch-to-configuration records which version it
# is), so comin builds and deploys a commit for real, offline.
{
  pkgs,
  mkVmLab,
  mkVmTest,
  vmNode,
  nativeSingle,
  soloMaster,
}:

let
  inherit (pkgs) lib;
  master = "192.168.1.2";
  lab = mkVmLab {
    overrides = nativeSingle // {
      gitServer = {
        enable = true;
        check.timeoutMinutes = 1;
      };
      autoUpgrade = {
        mode = "continuous";
        pollSeconds = 5;
      };
      clusterSshKey = lib.removeSuffix "\n" (builtins.readFile ./install-test-key.pub);
    };
    replace = {
      nodes.tmaster = soloMaster master;
      # Left out: the lab-hosted repository's address (its default).
      gitRepository = null;
    };
  };
  readUrl = "http://${master}:9418/lab.git";
  pushUrl = "git@${master}:lab.git";

  # The stand-in check (./hooks.nix's contract): fails for a tree with
  # `broken`, outlasts the timeout for one with `slow`; else generates a
  # Secret the first time and "renders" the tree's marker.
  check = pkgs.writeShellApplication {
    name = "nixlab-test-check";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      work=$1
      src=$work/src
      if [[ -e $src/broken ]]; then
        echo "error: the render failed (stand-in)"
        exit 1
      fi
      [[ ! -e $src/slow ]] || sleep 600
      : >"$work/generated"
      if [[ ! -e $src/secrets/k8s/demo/generated.yaml ]]; then
        mkdir -p "$src/secrets/k8s/demo"
        echo "generated: true" >"$src/secrets/k8s/demo/generated.yaml"
        echo secrets/k8s/demo/generated.yaml >"$work/generated"
      fi
      mkdir -p "$work/stage/demo"
      cp "$src/marker" "$work/stage/demo/marker"
      ln -s "$work/stage" "$work/render"
    '';
  };

  # The pushed lab: a stand-in system, built and switched to by comin.
  builder = pkgs.writeText "builder.sh" ''
    ${pkgs.coreutils}/bin/mkdir -p $out/bin
    ${pkgs.coreutils}/bin/printf '#!${pkgs.bash}/bin/bash\necho %s > /run/nixlab-test-deployed\n' "$marker" > $out/bin/switch-to-configuration
    ${pkgs.coreutils}/bin/chmod +x $out/bin/switch-to-configuration
  '';
  flake = pkgs.writeText "flake.nix" ''
    {
      outputs = _: {
        nixosConfigurations.tmaster.config = {
          services.comin.machineId = null;
          system.build.toplevel = derivation {
            name = "nixlab-test-system";
            system = "${pkgs.stdenv.hostPlatform.system}";
            builder = "${pkgs.bash}/bin/bash";
            args = [ ./builder.sh ];
            marker = builtins.readFile ./marker;
          };
        };
      };
    }
  '';
  # nixlab-test-push <version> [broken|slow]: a commit of the lab with that
  # version (and that flaw), pushed to main; its output in /root/push.log.
  push = pkgs.writeShellApplication {
    name = "nixlab-test-push";
    runtimeInputs = [
      pkgs.git
      pkgs.openssh
      pkgs.coreutils
    ];
    text = ''
      cd /root/lab
      git pull -q --rebase origin main 2>/dev/null || true
      cp ${flake} flake.nix
      cp ${builder} builder.sh
      printf '%s' "$1" >marker
      rm -f broken slow
      [[ -z ''${2:-} ]] || touch "$2"
      git add -A
      git commit -qm "$1 ''${2:-}"
      git push origin main >/root/push.log 2>&1 || { cat /root/push.log; exit 1; }
      cat /root/push.log
    '';
  };
  # What the master deployed last (comin's postDeploymentCommand).
  deployed = "cat /var/lib/nixlab/deployed";
  mainOf = "git ls-remote ${readUrl} refs/heads/main | cut -f1";
in
mkVmTest {
  name = "nixlab-git-server";
  inherit lab;
  node = {
    imports = [ (vmNode lab "tmaster" { cores = 2; }) ];
    modules.gitServer.check = check;
    # The stand-in system's builder is a plain store path, outside the
    # sandbox's inputs.
    nix.settings.sandbox = lib.mkForce false;
    environment.systemPackages = [ pkgs.git ];
  };
  extraNodes.laptop = {
    environment.systemPackages = [
      pkgs.git
      pkgs.openssh
      push
    ];
    programs.ssh.extraConfig = ''
      Host *
        StrictHostKeyChecking no
        UserKnownHostsFile /dev/null
    '';
    system.activationScripts.testKey.text = ''
      install -D -m 0600 ${./install-test-key} /root/.ssh/id_ed25519
    '';
  };

  subtests = [
    {
      name = "the repository is up, empty, readable from the LAN";
      steps = [
        {
          waitForUnit = "nixlab-git-http.service";
          timeout = 600;
        }
        {
          on = "laptop";
          waitForUnit = "multi-user.target";
        }
        {
          on = "laptop";
          desc = "the read side answers (no branches yet)";
          waitUntil = "git ls-remote ${readUrl}";
          timeout = 120;
        }
        {
          on = "laptop";
          desc = "a new lab, its remote the lab-hosted repository";
          succeed = "git init -q -b main /root/lab && git -C /root/lab remote add origin ${pushUrl} && git -C /root/lab config user.email you@example.com && git -C /root/lab config user.name you";
        }
        {
          on = "laptop";
          desc = "the git user has no shell";
          fail = "ssh git@${master} true";
        }
      ];
    }
    {
      name = "a valid push is checked, taken, rendered and deployed";
      steps = [
        {
          on = "laptop";
          succeed = "nixlab-test-push v1 | grep -c 'the check passed' >/dev/null";
          timeout = 300;
        }
        {
          on = "laptop";
          desc = "the generated Secret is committed on top of it";
          succeed = "cd /root/lab && git pull -q --rebase origin main && [ -f secrets/k8s/demo/generated.yaml ] && git log -1 --format=%s | grep -c 'chore(secrets): generate demo/generated' >/dev/null";
        }
        {
          on = "laptop";
          desc = "the render is in renderedBranch, readable over HTTP";
          succeed = "rm -rf /root/r && git clone -q -b k8s-rendered ${readUrl} /root/r && [ \"$(cat /root/r/demo/marker)\" = v1 ] && git -C /root/r log -1 --format=%s | grep -c 'render: main@' >/dev/null";
        }
        {
          desc = "the node deploys main from it (comin)";
          waitUntil = "[ \"$(cat /run/nixlab-test-deployed)\" = v1 ] && [ \"$(${deployed})\" = \"$(${mainOf}) done\" ]";
          timeout = 600;
        }
      ];
    }
    {
      name = "a push whose check fails is refused";
      steps = [
        {
          on = "laptop";
          fail = "nixlab-test-push v2 broken";
          timeout = 300;
        }
        {
          on = "laptop";
          desc = "it says why";
          succeed = "grep -c 'the render failed (stand-in)' /root/push.log >/dev/null && grep -c 'nothing was taken' /root/push.log >/dev/null";
        }
        {
          on = "laptop";
          desc = "main didn't move";
          succeed = "[ \"$(${mainOf})\" = \"$(git -C /root/lab rev-parse origin/main)\" ] && [ \"$(git -C /root/lab rev-parse HEAD)\" != \"$(${mainOf})\" ]";
        }
        {
          on = "laptop";
          desc = "one that takes longer than check.timeoutMinutes is refused too";
          fail = "nixlab-test-push v2 slow";
          timeout = 300;
        }
        {
          on = "laptop";
          succeed = "grep -c 'took longer than gitServer.check.timeoutMinutes' /root/push.log >/dev/null";
        }
        {
          desc = "the node stays on what it deployed";
          succeed = "[ \"$(cat /run/nixlab-test-deployed)\" = v1 ]";
        }
      ];
    }
    {
      name = "the rendered branch isn't pushed, and main isn't deleted";
      steps = [
        {
          on = "laptop";
          fail = "git -C /root/lab push -f origin HEAD:refs/heads/k8s-rendered";
        }
        {
          on = "laptop";
          fail = "git -C /root/lab push origin :main";
        }
      ];
    }
    {
      name = "the next valid push lands, and the node upgrades to it";
      steps = [
        {
          on = "laptop";
          succeed = "nixlab-test-push v3 | grep -c 'the check passed' >/dev/null";
          timeout = 300;
        }
        {
          desc = "the node deploys it";
          waitUntil = "[ \"$(cat /run/nixlab-test-deployed)\" = v3 ] && [ \"$(${deployed})\" = \"$(${mainOf}) done\" ]";
          timeout = 600;
        }
        {
          on = "laptop";
          desc = "and its render";
          succeed = "git -C /root/r pull -q && [ \"$(cat /root/r/demo/marker)\" = v3 ]";
        }
      ];
    }
  ];
}
