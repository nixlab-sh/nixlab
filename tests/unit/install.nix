# nix run .#install, without a machine to install (the VM test vm-install does
# a real one): it must refuse what it can't do, and run nixos-anywhere with the
# right arguments.
{
  mkTools,
  baseVars,
  testLib,
  pkgs,
  mkNode,
}:

let
  # With the test nodes: the template has none yet.
  inherit ((mkTools { vars = baseVars; })) install;
  # The same, tworker a NixOS machine nixlab didn't install (its OS layers
  # off: modules/os/).
  ownMachine =
    (mkTools {
      vars = baseVars // {
        nodes = baseVars.nodes // {
          tworker = baseVars.nodes.tworker // {
            ownsDisks = false;
            wipesOnBoot = false;
          };
        };
      };
    }).install;
  # add-node box, and the install as the repo would build it once box is in
  # vars.nix (nix run .#install re-evaluates it; the sandbox has no Nix),
  # nothing of nixos-anywhere's own reached (as `run` below).
  inherit ((mkTools { vars = baseVars; })) add-node;
  installBox =
    let
      tool =
        (mkTools {
          vars = baseVars // {
            nodes = baseVars.nodes // {
              box = mkNode "box" false { };
            };
          };
        }).install;
    in
    pkgs.writeShellScript "install-box" ''exec ${tool}/bin/nixlab-install "$@" --not-a-nixos-anywhere-option'';
  # A stand-in for ssh (NIXLAB_SSH), for the look at the disk before it's
  # erased: what lsblk shows there is $HOME/lsblk (and, as a table with
  # sizes, labels and mount points, $HOME/lsblk-table, if there is one), the
  # machine a nixlab node when $HOME/marker exists, lsblk's exit status
  # $HOME/rc (default 0). Every command it gets goes to $HOME/ssh.log.
  diskSsh = pkgs.writeShellScript "fake-ssh" ''
    cmd=$(${testLib.sshCommand} "''${@: -1}")
    echo "$cmd" >> "$HOME/ssh.log"
    case $cmd in
      *lsblk*)
        if [ -e "$HOME/marker" ]; then echo nixlab-node; fi
        cat "$HOME/lsblk"
        if [ -e "$HOME/lsblk-table" ]; then echo nixlab-table; cat "$HOME/lsblk-table"; fi
        exit "$(cat "$HOME/rc" 2>/dev/null || echo 0)"
        ;;
      *) exit 255 ;;
    esac
  '';
  # A run past the confirmation (--yes), nothing of nixos-anywhere's own
  # reached (the option it doesn't know stops it at once; the timeout is in
  # case it doesn't): its output in out.
  run =
    args:
    "timeout 60 nixlab-install tmaster root@10.0.0.9 --yes ${args} --not-a-nixos-anywhere-option >out 2>&1 || true";
  partitions = "printf '/dev/vda disk \\n/dev/vda1 part vfat\\n/dev/vda2 part ext4\\n' > $HOME/lsblk";
in
{
  tool-install = testLib.mkSandboxTest {
    name = "install";
    runtimeInputs = [
      install
    ];
    setup = ''
      mkdir repo && cd repo && touch flake.nix vars.nix
      mkdir -p $HOME/.config/sops/age && echo AGE-SECRET-KEY-TEST > $HOME/.config/sops/age/keys.txt
    '';
    steps = [
      {
        desc = "an unknown node is refused";
        fail = "nixlab-install nosuchnode root@10.0.0.9 --dry-run >/dev/null 2>&1";
      }
      {
        desc = "no age key, no install";
        fail = "SOPS_AGE_KEY_FILE=/nonexistent nixlab-install tmaster root@10.0.0.9 --dry-run >/dev/null 2>&1";
      }
      {
        # Cancelled. is printed, and the tool exits, right after the answer is
        # read: nothing after it ran. (Were nixos-anywhere run, the option it
        # doesn't know stops it at once, with more output; the timeout is in
        # case it doesn't.)
        desc = "a wrong confirmation cancels before anything runs";
        succeed = "if echo nope | timeout 60 nixlab-install tmaster root@10.0.0.9 --not-a-nixos-anywhere-option >out 2>&1; then exit 1; fi; grep -c 'This ERASES /dev/vda on root@10.0.0.9' out >/dev/null; [ \"$(tail -n 1 out)\" = Cancelled. ]";
      }
      {
        desc = "the flake is the repo (path:, so new files count) and the node";
        succeed = "nixlab-install tmaster root@10.0.0.9 --dry-run | grep -c -- \"--flake path:$PWD#tmaster\" >/dev/null";
      }
      {
        desc = "the age key goes along, and the target is passed on";
        succeed = "nixlab-install tmaster root@10.0.0.9 --dry-run | tr -d '\\\\' | grep -cE -- '--target-host root@10\\.0\\.0\\.9 --phases kexec,disko,install --extra-files ' >/dev/null";
      }
      {
        desc = "the reboot waits until after nixos-anywhere (and the TPM enrollment)";
        succeed = "nixlab-install tmaster root@10.0.0.9 --dry-run | grep -c 'then the machine reboots' >/dev/null";
      }
      {
        desc = "phases you choose are kept (without a reboot, none happens)";
        succeed = "out=$(nixlab-install tmaster root@10.0.0.9 --dry-run --phases disko,install | tr -d '\\\\') && grep -c -- '--phases disko,install ' <<<\"$out\" >/dev/null && ! grep -c 'reboots' <<<\"$out\" >/dev/null";
      }
      {
        desc = "no hardware config yet: it's read from the machine";
        succeed = "nixlab-install tmaster root@10.0.0.9 --dry-run | grep -c -- '--generate-hardware-config nixos-generate-config hosts/tmaster/hardware-configuration.nix' >/dev/null";
      }
      {
        desc = "with a hardware config, it's used as is";
        succeed = "touch hosts/tmaster/hardware-configuration.nix && ! nixlab-install tmaster root@10.0.0.9 --dry-run | grep -c -- --generate-hardware-config >/dev/null";
      }
      {
        desc = "other options go to nixos-anywhere";
        succeed = "nixlab-install tmaster root@10.0.0.9 --dry-run -i /k --build-on remote | grep -cE -- '-i /k --build-on remote' >/dev/null";
      }
      {
        desc = "--dry-run says the disk is looked at first, or (--wipe) erased whatever is on it";
        succeed = "nixlab-install tmaster root@10.0.0.9 --dry-run | grep -c 'is checked over SSH' >/dev/null && nixlab-install tmaster root@10.0.0.9 --dry-run --wipe | grep -c -- '--wipe: /dev/vda is erased whatever is on it' >/dev/null";
      }
    ];
  };

  # Before it erases the disk: partitions or filesystems on it, on a
  # machine that isn't a nixlab node, stop it unless --wipe (docs/coming-
  # from-nixos.md, "The warnings and refusals").
  tool-install-existing-disk = testLib.mkSandboxTest {
    name = "install-existing-disk";
    runtimeInputs = [ install ];
    setup = ''
      mkdir repo && cd repo && touch flake.nix vars.nix
      mkdir -p $HOME/.config/sops/age && echo AGE-SECRET-KEY-TEST > $HOME/.config/sops/age/keys.txt
      export NIXLAB_SSH=${diskSsh}
    '';
    steps = [
      {
        desc = "partitions with filesystems, no nixlab marker, no terminal: refused (--yes isn't --wipe), showing them, before anything runs";
        succeed = ''
          ${partitions}
          printf '/dev/vda  disk        20G\n/dev/vda2 part ext4 19G  old-root /\n' > $HOME/lsblk-table
          if timeout 60 nixlab-install tmaster root@10.0.0.9 --yes --not-a-nixos-anywhere-option >out 2>&1; then exit 1; fi
          grep -c '/dev/vda2 part ext4 19G  old-root /' out >/dev/null
          grep -c "isn't a nixlab node (no /etc/nixlab/installed)" out >/dev/null
          grep -c 'ownsDisks = false' out >/dev/null
          grep -c 'no terminal to confirm at' out >/dev/null
          [ "$(tail -n 1 out)" = "  - Erase it anyway: nixlab install tmaster root@10.0.0.9 --wipe (or run it at a terminal and type its name)" ]
        '';
      }
      {
        desc = "at a terminal: a wrong name cancels, nothing run";
        succeed = "echo nope > $HOME/tty; if NIXLAB_TTY=$HOME/tty timeout 60 nixlab-install tmaster root@10.0.0.9 --yes --not-a-nixos-anywhere-option >out 2>&1; then exit 1; fi; [ \"$(tail -n 1 out)\" = 'Cancelled. Nothing was changed.' ]";
      }
      {
        desc = "at a terminal: the node's name typed, it goes on";
        succeed = "echo tmaster > $HOME/tty; NIXLAB_TTY=$HOME/tty ${run ""}; ! grep -c 'Nothing was changed' out >/dev/null && grep -c 'has data on it' out >/dev/null; rm $HOME/lsblk-table";
      }
      {
        desc = "it looked at the node's disk, and for nixlab's marker";
        succeed = "grep -c 'lsblk -nrpo NAME,TYPE,FSTYPE /dev/vda' $HOME/ssh.log >/dev/null && grep -c /etc/nixlab/installed $HOME/ssh.log >/dev/null";
      }
      {
        desc = "a filesystem on the whole disk is data too";
        succeed = "echo '/dev/vda disk btrfs' > $HOME/lsblk; ${run ""}; grep -c '/dev/vda (disk, btrfs)' out >/dev/null";
      }
      {
        desc = "a blank disk goes on";
        succeed = "echo '/dev/vda disk ' > $HOME/lsblk; ${run ""}; ! grep -c 'has data on it' out >/dev/null";
      }
      {
        desc = "a nixlab node (its marker) goes on: reinstalling it";
        succeed = "${partitions}; touch $HOME/marker; ${run ""}; rm $HOME/marker; ! grep -c 'has data on it' out >/dev/null";
      }
      {
        desc = "--wipe: erased without a look";
        succeed = "${partitions}; rm -f $HOME/ssh.log; ${run "--wipe"}; ! grep -c 'has data on it' out >/dev/null && ! grep -c lsblk $HOME/ssh.log >/dev/null 2>&1";
      }
      {
        desc = "no disk partitioned (--phases without disko): no look";
        succeed = "${partitions}; rm -f $HOME/ssh.log; ${run "--phases install"}; ! grep -c 'has data on it' out >/dev/null && ! grep -c lsblk $HOME/ssh.log >/dev/null 2>&1";
      }
      {
        desc = "can't look (lsblk fails): refused, nothing erased";
        succeed = "echo 32 > $HOME/rc; ${run ""}; rm $HOME/rc; grep -c \"couldn't look at /dev/vda on root@10.0.0.9\" out >/dev/null && grep -c -- '--wipe' out >/dev/null";
      }
    ];
  };

  # add-node on a machine that may still hold data: it never passes --wipe
  # for you. Partitions with no nixlab marker: refused without a terminal,
  # on with the node's name typed, or with your own --wipe.
  tool-add-node-existing-disk = testLib.mkSandboxTest {
    name = "add-node-existing-disk";
    runtimeInputs = [
      add-node
      pkgs.git
    ];
    setup = ''
      mkdir repo && cd repo && touch flake.nix
      printf '{\n  nodes = {\n  };\n}\n' > vars.nix
      git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm init
      mkdir -p $HOME/.config/sops/age && echo AGE-SECRET-KEY-TEST > $HOME/.config/sops/age/keys.txt
      export NIXLAB_SSH=${diskSsh} NIXLAB_INSTALL=${installBox}
      ${partitions}
    '';
    steps = [
      {
        desc = "no terminal, no --wipe: refused, nothing erased";
        succeed = ''
          if timeout 120 nixlab-add-node box root@10.0.0.9 --disk /dev/vda --yes --no-commit >out 2>&1; then exit 1; fi
          grep -c 'no terminal to confirm at' out >/dev/null
          grep -c 'lsblk -nrpo NAME,TYPE,FSTYPE /dev/vda' $HOME/ssh.log >/dev/null
          git checkout -q HEAD -- vars.nix
        '';
      }
      {
        desc = "the node's name typed at a terminal: it goes on";
        succeed = ''
          echo box > $HOME/tty
          NIXLAB_TTY=$HOME/tty timeout 120 nixlab-add-node box root@10.0.0.9 --disk /dev/vda --yes --no-commit >out 2>&1 || true
          grep -c 'has data on it' out >/dev/null && ! grep -c 'Nothing was changed' out >/dev/null
          git checkout -q HEAD -- vars.nix
        '';
      }
      {
        desc = "your --wipe: it goes on without a look";
        succeed = ''
          rm -f $HOME/ssh.log
          timeout 120 nixlab-add-node box root@10.0.0.9 --disk /dev/vda --yes --wipe --no-commit >out 2>&1 || true
          ! grep -c 'has data on it' out >/dev/null && ! grep -c lsblk $HOME/ssh.log >/dev/null 2>&1
        '';
      }
    ];
  };

  # A node whose disks nixlab doesn't own (os.ownsDisks off) is never
  # installed: nixlab goes into the NixOS it runs.
  tool-install-own-machine = testLib.mkSandboxTest {
    name = "install-own-machine";
    runtimeInputs = [ ownMachine ];
    setup = ''
      mkdir repo && cd repo && touch flake.nix vars.nix
      mkdir -p $HOME/.config/sops/age && echo AGE-SECRET-KEY-TEST > $HOME/.config/sops/age/keys.txt
    '';
    steps = [
      {
        desc = "ownsDisks off: refused (--wipe or not), pointing at nixosModules";
        succeed = ''
          if nixlab-install tworker root@10.0.0.9 --dry-run --wipe >out 2>&1; then exit 1; fi
          grep -c 'ownsDisks is off for it' out >/dev/null
          grep -c 'nixosModules.tworker' out >/dev/null
        '';
      }
      {
        desc = "the others still install";
        succeed = "nixlab-install tmaster root@10.0.0.9 --dry-run | grep -c -- '--flake path:' >/dev/null";
      }
    ];
  };
}
