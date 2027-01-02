# NixOS VM test of the lab-hosted repository (modules/core/git-server):
# one toggle, gitServer.enable, on a lab whose repository is elsewhere
# (gitRepository: a laptop on the LAN stands in for GitHub, serving it over
# HTTP). Machines are numbered by name: laptop .1, tmaster .2. Checks that:
# - at the deploy that turns it on, the master runs its own Forgejo and copies the
#   repository into it by itself (main and the rendered branch), puts
#   nixlab's workflow in it, and its runner checks that commit (Forgejo
#   Actions, asynchronously); the checked branch moves, and the master
#   deploys it (comin, autoUpgrade.mode = "continuous", from Forgejo);
# - the lab's users (alice, an admin, and bob: tests/labs/base.nix) get an
#   account each, alice a Forgejo admin; alice pushes with her own
#   password (the generated Secret nixlab-git-user-alice, here the VM
#   fixture's), bob, read-only, can't; Renovate's account may push (its
#   run needs the internet: its settings are unit-tested,
#   tests/unit/git-server.nix);
# - nixlab's pre-step (nixlab-remote: every nixlab command runs it) only
#   says so without a terminal, and with --yes points the laptop's origin
#   at Forgejo, keeping the old one as `previous`;
# - a valid push is checked, rendered (renderedBranch) and deployed; a
#   push whose check fails, or outlasts gitServer.check.timeoutMinutes, is
#   taken (no check inside git push) but fails its commit status, and the
#   checked branch and the master stay where they were;
# - turning it off: a commit of that, pushed straight to Forgejo, fails
#   its check (gitRepository doesn't have it); the pre-step pushes the next
#   one to gitRepository first, then to Forgejo, and points origin back;
#   it passes, and the master deploys it.
# Stand-ins (no internet, no flake inputs in a VM): the runner's check
# (modules.gitServer.check: the real one renders the lab and evaluates
# every node; its steps are unit-tested, tests/unit/git-server.nix), the
# steps around it the real ones; and the pushed "lab", a flake whose
# nixosConfigurations.tmaster is a tiny system (its switch-to-configuration
# records which version it is), so comin builds and deploys a commit for
# real, offline. (So the master's own configuration never changes here:
# that turning gitServer off points every reader back is the unit test's.)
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
  fixtureClusterKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINQikzJAGHQg2Uh04/LbB8kXhej48EAnaF6xUsOub1Lo egor@main";
  upstream = "http://192.168.1.1:8000/upstream.git";
  labArgs = {
    overrides = nativeSingle // {
      gitRepository = upstream;
      # The public half of the VM fixtures' private_ssh_key
      # (tests/vm/secrets.yaml), which signs the checked branch here.
      clusterSshKey = fixtureClusterKey;
      gitServer = {
        enable = true;
        check.timeoutMinutes = 1;
      };
      autoUpgrade = {
        mode = "continuous";
        pollSeconds = 5;
      };
    };
    replace.nodes.tmaster = soloMaster master;
  };
  lab = mkVmLab labArgs;
  # nixlab's pre-step (tools/ops/remote.nix), as the laptop's `nixlab` has
  # it: with gitServer on, and (after the laptop turned it off) off.
  varsOn = (testLabArgs labArgs).vars;
  remoteOn = (mkTools { vars = varsOn; }).remote;
  remoteOff = (mkTools { vars = lib.recursiveUpdate varsOn { gitServer.enable = false; }; }).remote;
  readUrl = "http://${master}:3030/homelab/lab.git";
  pushUrl = "https://git.yourdomain.example.com/homelab/lab.git";
  # Forgejo itself (gitServer.webPort): the gateway's way in, the laptop
  # let in too here (no gateway in this test).
  api = "http://127.0.0.1:3031/api/v1/repos/homelab/lab";
  # A branch's commit in Forgejo (on the master).
  branchOf = b: "git ls-remote ${readUrl} refs/heads/${b} | cut -f1";
  # The checked branch: a signed commit (nixlab-git-sign, the cluster key)
  # on top of the commit that passed, with its tree. Its parent, once its
  # signature checks out (as the nodes check it).
  checkedParent =
    "{ git init -q /tmp/v 2>/dev/null || true; } && git -C /tmp/v fetch -q ${readUrl} checked"
    + " && echo 'nixlab namespaces=\"git\" ${fixtureClusterKey}' > /tmp/v/signers"
    + " && git -C /tmp/v -c gpg.ssh.allowedSignersFile=/tmp/v/signers verify-commit FETCH_HEAD 2>/dev/null"
    + " && git -C /tmp/v rev-parse FETCH_HEAD^";
  # A commit's check, as Forgejo Actions reports it: success, failure, pending.
  statusOf = sha: "curl -sf ${api}/commits/${sha}/status | jq -r .state";
  # Forgejo's API as its admin (its token, on the master).
  asAdmin =
    path:
    "curl -sf -H \"Authorization: token $(cat /var/lib/nixlab-git/token)\" http://127.0.0.1:3031/api/v1/${path}";
  # A user's push over HTTP with their own password (the VM fixtures'
  # tests/vm/secrets/k8s/nixlab-git/nixlab-git-user-<name>.yaml).
  pushAs =
    user: password: branch:
    "cd /root/lab && git push -q http://${user}:${password}@${master}:3031/homelab/lab.git HEAD:refs/heads/${branch}";

  # The stand-in check (./check.nix's contract): fails for a tree with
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
      exec python3 ${./git-http.py} /srv/git 8000
    '';
  };
  # nixlab-test-push <version> [broken|slow|off]: a commit of the lab with
  # that version (and that flaw, or gitServer turned off), pushed to main; its output in /root/push.log.
  push = pkgs.writeShellApplication {
    name = "nixlab-test-push";
    runtimeInputs = [
      pkgs.git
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
  # The master deployed version v (comin, from the checked branch: the
  # same system for a commit that changes nothing in it, like the generated
  # Secret's, isn't deployed again).
  deploys = v: {
    desc = "the master deploys ${v} (comin, from the checked branch)";
    waitUntil = "[ \"$(cat /run/nixlab-test-deployed)\" = ${v} ] && grep -c ' done$' ${deployedFile} >/dev/null";
    timeout = 600;
  };
  deployedFile = "/var/lib/nixlab/deployed";
in
mkVmTest {
  name = "nixlab-git-server";
  inherit lab;
  node = {
    imports = [
      (vmNode lab "tmaster" {
        cores = 2;
        memory = 3072;
      })
    ];
    modules.gitServer.check = check;
    # (The laptop pushes straight to Forgejo: no gateway here.)
    modules.gitServer.extraWebSources = [ "192.168.1.1" ];
    # The stand-in system's builder is a plain store path, outside the
    # sandbox's inputs.
    nix.settings.sandbox = lib.mkForce false;
    environment.systemPackages = [
      pkgs.git
      pkgs.curl
      pkgs.jq
    ];
  };
  extraNodes.laptop = {
    environment.systemPackages = [
      pkgs.git
      pkgs.curl
      push
      remoteOn
    ];
    systemd.services.upstream = {
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      serviceConfig.ExecStart = lib.getExe seed;
    };
    networking.firewall.allowedTCPPorts = [ 8000 ];
  };

  subtests = [
    {
      name = "turned on: Forgejo copies the repository, checks it, the master deploys from it";
      steps = [
        {
          on = "laptop";
          waitForUnit = "upstream.service";
          timeout = 600;
        }
        {
          waitForUnit = "nixlab-git-repository.service";
          timeout = 900;
        }
        {
          desc = "main and the rendered branch, copied from gitRepository";
          waitUntil = "git ls-remote ${readUrl} | grep -c refs/heads/k8s-rendered >/dev/null && [ -n \"$(${branchOf "main"})\" ]";
          timeout = 300;
        }
        {
          desc = "nixlab's workflow is in it, its run passes, and the checked branch moves to its last commit (the generated Secret's, skip ci)";
          waitUntil = "curl -sf '${api}/contents/.forgejo/workflows/nixlab.yml' >/dev/null && curl -sf '${api}/contents/secrets/k8s/demo/generated.yaml' >/dev/null && [ \"$(${checkedParent})\" = \"$(${branchOf "main"})\" ]";
          timeout = 900;
        }
        (deploys "v1")
        {
          on = "laptop";
          desc = "its plain HTTP port on the LAN (gitServer.port) only serves git's fetches: no web UI, no API, no push";
          succeed = lib.concatStringsSep " && " (
            map
              (
                path: "[ \"$(curl -s -o /dev/null -w '%{http_code}' '${"http://${master}:3030"}${path}')\" = 403 ]"
              )
              [
                "/"
                "/api/v1/version"
                "/user/login"
                "/homelab/lab.git/info/refs?service=git-receive-pack"
                "/homelab/lab/src/branch/main"
              ]
            ++ [
              "[ \"$(curl -s -o /dev/null -w '%{http_code}' -X POST 'http://${master}:3030/homelab/lab.git/git-receive-pack')\" = 403 ]"
              "git ls-remote ${readUrl} refs/heads/main | grep -c main >/dev/null"
            ]
          );
        }
        {
          desc = "for the laptop: a token of its admin (the test's stand-in for its password)";
          succeed = "cp /var/lib/nixlab-git/token /tmp/shared/forgejo-token";
        }
      ];
    }
    {
      name = "the next nixlab command points origin at it";
      steps = [
        {
          on = "laptop";
          succeed = lib.concatStringsSep " && " [
            "git clone -q /srv/git/upstream.git /root/lab"
            "git -C /root/lab config user.email you@example.com && git -C /root/lab config user.name you"
            # Forgejo through the gateway, as you'd reach it: here straight
            # to its port, with the admin's token.
            "git config --global url.\"http://nixlab:$(cat /tmp/shared/forgejo-token)@${master}:3031/\".insteadOf https://git.yourdomain.example.com/"
          ];
        }
        {
          on = "laptop";
          desc = "without a terminal it only says so";
          succeed = "cd /root/lab && nixlab-remote --pre-step 2>&1 | grep -c 'nixlab remote --yes' >/dev/null && [ \"$(git config remote.origin.url)\" = /srv/git/upstream.git ]";
        }
        {
          on = "laptop";
          desc = "--yes: origin is Forgejo, the old one kept";
          succeed = "cd /root/lab && nixlab-remote --yes && [ \"$(git config remote.origin.url)\" = ${pushUrl} ] && [ \"$(git config remote.previous.url)\" = /srv/git/upstream.git ]";
        }
        {
          on = "laptop";
          desc = "and then it's quiet";
          succeed = "cd /root/lab && [ -z \"$(nixlab-remote --pre-step 2>&1)\" ]";
        }
      ];
    }
    {
      name = "the lab's users: an account each, pushing with their own password";
      steps = [
        {
          waitForUnit = "nixlab-git-users.service";
          timeout = 300;
        }
        {
          desc = "alice is a Forgejo admin, bob isn't; Renovate's account may push";
          succeed = lib.concatStringsSep " && " [
            "${asAdmin "users/alice"} | jq -e .is_admin"
            "${asAdmin "users/bob"} | jq -e '.is_admin | not'"
            "${asAdmin "repos/homelab/lab/collaborators/renovate"}"
          ];
        }
        {
          on = "laptop";
          desc = "alice pushes with her own password";
          succeed = pushAs "alice" "test-alice" "from-alice";
          timeout = 120;
        }
        {
          on = "laptop";
          desc = "bob can't: his account reads, only admins push";
          fail = pushAs "bob" "test-bob" "from-bob";
          timeout = 120;
        }
        {
          desc = "alice's branch is there";
          succeed = "[ -n \"$(${branchOf "from-alice"})\" ] && [ -z \"$(${branchOf "from-bob"})\" ]";
        }
      ];
    }
    {
      name = "a valid push is checked, rendered and deployed";
      steps = [
        {
          on = "laptop";
          succeed = "nixlab-test-push v2";
          timeout = 300;
        }
        {
          desc = "its check passes and the checked branch moves to it";
          waitUntil = "sha=$(${branchOf "main"}) && [ \"$(${statusOf "$sha"})\" = success ] && [ \"$(${checkedParent})\" = \"$sha\" ]";
          timeout = 600;
        }
        {
          on = "laptop";
          desc = "the render is in renderedBranch";
          succeed = "rm -rf /root/r && git clone -q -b k8s-rendered ${readUrl} /root/r && [ \"$(cat /root/r/demo/marker)\" = v2 ]";
        }
        (deploys "v2")
        {
          on = "laptop";
          desc = "an unsigned commit on the checked branch (what a machine between the nodes and the git server could serve)";
          succeed = "rm -rf /root/evil && git clone -q -b checked ${readUrl} /root/evil && cd /root/evil && echo v-evil > marker && git -c user.email=e@e -c user.name=e commit -qam evil && git push -q -f http://nixlab:$(cat /tmp/shared/forgejo-token)@${master}:3031/homelab/lab.git HEAD:refs/heads/checked";
        }
        {
          desc = "is never deployed: comin checks the signature (watched until nixlab-git-sign puts the signed one back)";
          succeed = "for i in $(seq 40); do [ \"$(cat /run/nixlab-test-deployed)\" = v2 ] || exit 1; sleep 1; done";
          timeout = 120;
        }
        {
          desc = "the signed one is back";
          waitUntil = "[ \"$(${checkedParent})\" = \"$(${branchOf "main"})\" ] && [ \"$(cat /run/nixlab-test-deployed)\" = v2 ]";
          timeout = 120;
        }
      ];
    }
    {
      name = "a failing push is taken, but never deployed";
      steps = [
        {
          on = "laptop";
          desc = "git push itself doesn't wait for the check";
          succeed = "nixlab-test-push v3 broken";
          timeout = 120;
        }
        {
          desc = "its check fails";
          waitUntil = "[ \"$(${statusOf "$(${branchOf "main"})"})\" = failure ]";
          timeout = 600;
        }
        {
          on = "laptop";
          desc = "one that takes longer than check.timeoutMinutes fails too";
          succeed = "nixlab-test-push v3 slow";
          timeout = 120;
        }
        {
          waitUntil = "[ \"$(${statusOf "$(${branchOf "main"})"})\" = failure ]";
          timeout = 600;
        }
        {
          desc = "the checked branch, the render and the master stay on v2";
          succeed = "[ \"$(${checkedParent})\" != \"$(${branchOf "main"})\" ] && [ \"$(cat /run/nixlab-test-deployed)\" = v2 ] && git -C /tmp clone -q -b k8s-rendered ${readUrl} r3 && [ \"$(cat /tmp/r3/demo/marker)\" = v2 ]";
        }
      ];
    }
    {
      name = "turned off: back to gitRepository, the same way";
      steps = [
        {
          on = "laptop";
          succeed = "nixlab-test-push v4 off";
          timeout = 120;
        }
        {
          desc = "pushed straight to Forgejo, its check fails: gitRepository doesn't have it";
          waitUntil = "[ \"$(${statusOf "$(${branchOf "main"})"})\" = failure ]";
          timeout = 600;
        }
        {
          on = "laptop";
          desc = "the pre-step pushes it to gitRepository first, then to Forgejo, and points origin back";
          succeed = "cd /root/lab && ${lib.getExe remoteOff} --yes && [ \"$(git config remote.origin.url)\" = /srv/git/upstream.git ] && [ \"$(git config remote.lab.url)\" = ${pushUrl} ] && [ \"$(git rev-parse HEAD)\" = \"$(git ls-remote /srv/git/upstream.git refs/heads/main | cut -f1)\" ]";
          timeout = 120;
        }
        {
          desc = "its check passes now, and the checked branch moves to it";
          waitUntil = "sha=$(${branchOf "main"}) && [ \"$(${statusOf "$sha"})\" = success ] && [ \"$(${checkedParent})\" = \"$sha\" ]";
          timeout = 600;
        }
        (deploys "v4")
      ];
    }
  ];
}
