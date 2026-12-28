# NixOS VM test of the lab-hosted repository (modules/core/git-server):
# one toggle, gitServer.enable, on a lab whose repository is elsewhere
# (gitRepository: a laptop on the LAN stands in for GitHub, serving it
# over HTTP). Machines are numbered by name: laptop .1, tmaster .2. Checks
# that:
# - at the deploy that turns it on, the master mirrors the repository by
#   itself (main and the rendered branch) and deploys main from its own
#   copy (comin, autoUpgrade.mode = "continuous");
# - nixlab's pre-step (nixlab-remote: every nixlab command runs it) only
#   says so without a terminal, and with --yes points the laptop's origin
#   at the lab-hosted repository, keeping the old one as `previous`;
# - a valid push is taken: the check passes, the Secret it generated is
#   committed on top, the render lands in renderedBranch, and the master
#   deploys it;
# - a push whose check fails, or outlasts gitServer.check.timeoutMinutes, is
#   refused, and so are pushing renderedBranch and deleting main: main and
#   the master stay where they were;
# - the git user runs git's commands only, no shell;
# - turning it off reverses it: a push of that alone is refused until
#   gitRepository has the commit; the pre-step pushes it there, then to the
#   lab, and points origin back.
# The check is a stand-in (modules.gitServer.check): the real one renders
# the lab and evaluates every node, which needs the lab's flake inputs
# (nixpkgs, nixlab), not in a VM; the hooks around it (the niced, timed-out
# run, the refusals, the publishing) are the real ones, and the real
# check's steps are unit-tested (tests/unit/git-server.nix). Likewise the
# pushed "lab" is a flake whose nixosConfigurations.tmaster is a tiny
# stand-in system (its switch-to-configuration records which version it
# is), so comin builds and deploys a commit for real, offline.
{
  pkgs,
  mkTools,
  testLabArgs,
  mkVmLab,
  mkVmTest,
  vmNode,
  nativeSingle,
  soloMaster,
}:

let
  inherit (pkgs) lib;
  master = "192.168.1.2";
  upstream = "http://192.168.1.1:8000/upstream.git";
  labArgs = {
    overrides = nativeSingle // {
      gitRepository = upstream;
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
    replace.nodes.tmaster = soloMaster master;
  };
  lab = mkVmLab labArgs;
  # nixlab's pre-step (tools/ops/remote.nix), as the laptop's `nixlab` has
  # it: with gitServer on, and (after the laptop turned it off) off.
  varsOn = (testLabArgs labArgs).vars;
  remoteOn = (mkTools { vars = varsOn; }).remote;
  remoteOff = (mkTools { vars = lib.recursiveUpdate varsOn { gitServer.enable = false; }; }).remote;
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
  # Its settings, as far as the hook reads them (gitServer, gitRepository).
  standInVars = pkgs.writeText "vars.nix" ''
    {
      gitServer.enable = true;
      gitRepository = "${upstream}";
    }
  '';
  # The laptop's "GitHub": the lab as it was before gitServer, its main and
  # the rendered branch CI left, served read-only over HTTP (and pushed to
  # as a local path).
  seed = pkgs.writeShellApplication {
    name = "nixlab-test-upstream";
    runtimeInputs = [
      pkgs.git
      pkgs.coreutils
      pkgs.python3
    ];
    text = ''
      if [[ ! -d /srv/git/upstream.git ]]; then
        rm -rf /root/seed && mkdir -p /root/seed /srv/git && cd /root/seed
        git init -q -b main
        cp ${flake} flake.nix
        cp ${builder} builder.sh
        cp ${standInVars} vars.nix
        printf v1 >marker
        git add -A && git -c user.email=ci@test -c user.name=ci commit -qm v1
        git init -q --bare -b main /srv/git/upstream.git
        git push -q /srv/git/upstream.git main
        git checkout -q --orphan k8s-rendered && git rm -rqf . && mkdir demo && printf v1 >demo/marker
        git add -A && git -c user.email=ci@test -c user.name=ci commit -qm "render: main"
        git push -q /srv/git/upstream.git k8s-rendered
      fi
      exec python3 ${../../modules/core/git-server/git-http.py} /srv/git 8000
    '';
  };
  # nixlab-test-push <version> [broken|slow|off]: a commit of the lab with
  # that version (and that flaw, or gitServer turned off), pushed to main; its output in /root/push.log.
  push = pkgs.writeShellApplication {
    name = "nixlab-test-push";
    runtimeInputs = [
      pkgs.git
      pkgs.openssh
      pkgs.coreutils
      pkgs.gnused
    ];
    text = ''
      cd /root/lab
      git pull -q --rebase origin main 2>/dev/null || true
      cp ${flake} flake.nix
      cp ${builder} builder.sh
      printf '%s' "$1" >marker
      rm -f broken slow
      case ''${2:-} in
        "") ;;
        off) sed -i 's/enable = true/enable = false/' vars.nix ;;
        *) touch "$2" ;;
      esac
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
      remoteOn
    ];
    systemd.services.upstream = {
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      serviceConfig.ExecStart = lib.getExe seed;
    };
    networking.firewall.allowedTCPPorts = [ 8000 ];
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
      name = "turned on: the master mirrors the repository by itself and deploys from its copy";
      steps = [
        {
          on = "laptop";
          waitForUnit = "upstream.service";
          timeout = 600;
        }
        {
          on = "laptop";
          waitUntil = "git ls-remote ${upstream} refs/heads/main | grep -c main >/dev/null";
          timeout = 120;
        }
        {
          desc = "main and the rendered branch, mirrored";
          waitUntil = "[ \"$(${mainOf})\" = \"$(git ls-remote ${upstream} refs/heads/main | cut -f1)\" ] && git ls-remote ${readUrl} | grep -c refs/heads/k8s-rendered >/dev/null";
          timeout = 600;
        }
        {
          desc = "the master deploys main from its own copy (comin)";
          waitUntil = "[ \"$(cat /run/nixlab-test-deployed)\" = v1 ] && [ \"$(${deployed})\" = \"$(${mainOf}) done\" ]";
          timeout = 600;
        }
        {
          on = "laptop";
          desc = "the git user has no shell";
          fail = "ssh git@${master} true";
        }
      ];
    }
    {
      name = "the next nixlab command points origin at it";
      steps = [
        {
          on = "laptop";
          succeed = "git clone -q /srv/git/upstream.git /root/lab && git -C /root/lab config user.email you@example.com && git -C /root/lab config user.name you";
        }
        {
          on = "laptop";
          desc = "without a terminal it only says so";
          succeed = "cd /root/lab && nixlab-remote --pre-step 2>&1 | grep -c 'nixlab remote --yes' >/dev/null && [ \"$(git remote get-url origin)\" = /srv/git/upstream.git ]";
        }
        {
          on = "laptop";
          desc = "--yes: origin is the lab-hosted repository, the old one kept";
          succeed = "cd /root/lab && nixlab-remote --yes && [ \"$(git remote get-url origin)\" = ${pushUrl} ] && [ \"$(git remote get-url previous)\" = /srv/git/upstream.git ]";
        }
        {
          on = "laptop";
          desc = "and then it's quiet";
          succeed = "cd /root/lab && [ -z \"$(nixlab-remote --pre-step 2>&1)\" ]";
        }
      ];
    }
    {
      name = "a valid push is checked, taken, rendered and deployed";
      steps = [
        {
          on = "laptop";
          succeed = "nixlab-test-push v2 | grep -c 'the check passed' >/dev/null";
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
          succeed = "rm -rf /root/r && git clone -q -b k8s-rendered ${readUrl} /root/r && [ \"$(cat /root/r/demo/marker)\" = v2 ] && git -C /root/r log -1 --format=%s | grep -c 'render: main@' >/dev/null";
        }
        {
          desc = "the master deploys it";
          waitUntil = "[ \"$(cat /run/nixlab-test-deployed)\" = v2 ] && [ \"$(${deployed})\" = \"$(${mainOf}) done\" ]";
          timeout = 600;
        }
      ];
    }
    {
      name = "a push whose check fails is refused";
      steps = [
        {
          on = "laptop";
          fail = "nixlab-test-push v3 broken";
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
          succeed = "[ \"$(git ls-remote ${readUrl} refs/heads/main | cut -f1)\" = \"$(git -C /root/lab rev-parse origin/main)\" ] && [ \"$(git -C /root/lab rev-parse HEAD)\" != \"$(git -C /root/lab rev-parse origin/main)\" ]";
        }
        {
          on = "laptop";
          desc = "one that takes longer than check.timeoutMinutes is refused too";
          fail = "nixlab-test-push v3 slow";
          timeout = 300;
        }
        {
          on = "laptop";
          succeed = "grep -c 'took longer than gitServer.check.timeoutMinutes' /root/push.log >/dev/null";
        }
        {
          on = "laptop";
          desc = "the rendered branch isn't pushed, and main isn't deleted";
          succeed = "! git -C /root/lab push -f origin HEAD:refs/heads/k8s-rendered && ! git -C /root/lab push origin :main";
        }
        {
          desc = "the master stays on what it deployed";
          succeed = "[ \"$(cat /run/nixlab-test-deployed)\" = v2 ]";
        }
      ];
    }
    {
      name = "turned off: back to gitRepository, the same way";
      steps = [
        {
          on = "laptop";
          desc = "turning it off, pushed to the lab alone, is refused: gitRepository doesn't have it";
          fail = "nixlab-test-push v4 off";
          timeout = 300;
        }
        {
          on = "laptop";
          succeed = "grep -c 'turns gitServer off' /root/push.log >/dev/null";
        }
        {
          on = "laptop";
          desc = "the pre-step pushes it to gitRepository, then to the lab, and points origin back";
          succeed = "cd /root/lab && ${lib.getExe remoteOff} --yes && [ \"$(git remote get-url origin)\" = /srv/git/upstream.git ] && [ \"$(git remote get-url lab)\" = ${pushUrl} ] && [ \"$(git rev-parse HEAD)\" = \"$(git ls-remote ${upstream} refs/heads/main | cut -f1)\" ] && [ \"$(git rev-parse HEAD)\" = \"$(git ls-remote ${readUrl} refs/heads/main | cut -f1)\" ]";
          timeout = 300;
        }
        {
          desc = "the master deploys it";
          waitUntil = "[ \"$(cat /run/nixlab-test-deployed)\" = v4 ]";
          timeout = 600;
        }
      ];
    }
  ];
}
