# nixlab keep (tools/install/keep.nix: `sh nixlab.sh try --keep`), run in
# the build sandbox on a copy of the demo lab (demo/), with every answer
# scripted (NIXLAB_*) and the real init behind it: the new lab has a NEW
# age key and nothing encrypted for the demo's published one, your answers
# and the demo's apps (as the tour left them) in vars.nix, none of the
# demo-only bits, and a remote (a local bare repository) it pushed to only
# when told to. It refuses outside a demo lab, a folder that already holds
# a lab, and the demo's key as yours; --dry-run changes nothing.
{
  pkgs,
  testLib,
  tools,
}:

let
  inherit (pkgs) lib;
  demoVars = import ../../demo/vars.nix;
  # The template, its leak guard runnable here (no /usr/bin/env in the
  # sandbox): keep commits through it, as on your machine.
  template = pkgs.runCommand "template" { } ''
    cp -r ${../../template} $out && chmod -R u+w $out
    patchShebangs $out/.githooks
  '';
  keep = import ../../tools/install/keep.nix {
    inherit pkgs template;
    tools = { inherit (tools) init secrets; };
    varsPath = "vars.nix";
    mkTool = a: pkgs.writeShellApplication (a // { name = "nixlab-${a.name}"; });
  };
  remote = "file://$TMPDIR/remote.git";
  answers = lib.concatStringsSep " " [
    "NIXLAB_USERNAME=egor"
    "NIXLAB_TIMEZONE=Asia/Almaty"
    "NIXLAB_LAN_SUBNET=192.168.7.0/24"
    "NIXLAB_LAN_GATEWAY=192.168.7.1"
    "NIXLAB_LAN_OK=y"
    "NIXLAB_CLOUDFLARE=n"
    "NIXLAB_DOMAIN=home.arpa"
  ];
  passwords = "printf 'pw-test-1\\npw-test-1\\n'";
  appsOf = dir: "nix-instantiate --eval --strict -E '(import ${dir}/vars.nix).apps'";
  demoPub = "$(age-keygen -y $TMPDIR/demo/age-key.txt)";
in
{
  keep = testLib.mkSandboxTest {
    name = "keep";
    runtimeInputs = [
      keep
      pkgs.age
      pkgs.git
      pkgs.gnugrep
      pkgs.nix
      pkgs.sops
    ];
    setup = ''
      cd "$TMPDIR"
      cp -r ${../../demo} demo && chmod -R u+w demo && cd demo
      # As the tour leaves it: Vaultwarden added (chapter 1), then native
      # (chapter 3, its own line outside apps).
      sed -i '/uptime-kuma\.enable = true;/a\    vaultwarden.enable = true;' vars.nix
      sed -i 's|^}$|  apps.vaultwarden.runtime = "native";\n}|' vars.nix
      cp vars.nix ../demo-vars.before
      git init -q --bare $TMPDIR/remote.git
      git init -q --bare $TMPDIR/remote2.git
    '';
    steps = [
      {
        desc = "outside a demo lab it refuses, naming why";
        succeed = lib.concatStringsSep " && " [
          "cp -r ${../../template} ../notdemo && chmod -R u+w ../notdemo"
          "! (cd ../notdemo && nixlab-keep ../x > ../out 2>&1)"
          "grep -q \"isn't nixlab's demo lab\" ../out && [ ! -e ../x ]"
        ];
      }
      {
        desc = "a folder that already holds a lab is refused, and left alone";
        succeed = lib.concatStringsSep " && " [
          "mkdir ../haslab && echo '{ }' > ../haslab/vars.nix"
          "! nixlab-keep ../haslab > ../out 2>&1"
          "grep -q 'already holds a lab' ../out && [ \"$(ls -A ../haslab)\" = vars.nix ]"
        ];
      }
      {
        desc = "the demo's published key as yours (SOPS_AGE_KEY_FILE) is refused";
        succeed = "! SOPS_AGE_KEY_FILE=$PWD/age-key.txt nixlab-keep ../x > ../out 2>&1 && grep -q \"the demo's published key\" ../out && [ ! -e ../x ]";
      }
      {
        desc = "--dry-run shows every step and changes nothing";
        succeed = lib.concatStringsSep " && " [
          "nixlab-keep ../mylab --dry-run > ../dry"
          "grep -q 'nothing is changed, nothing pushed' ../dry"
          "grep -q 'nixlab init' ../dry && grep -q 'vaultwarden' ../dry && grep -q 'push it only once you say so' ../dry"
          "[ ! -e ../mylab ] && [ ! -e $HOME/.config/sops/age/keys.txt ]"
        ];
      }
      {
        desc = "it keeps the demo as a new lab, pushed to the remote it was given";
        succeed = "${passwords} | ${answers} NIXLAB_REPO=${remote} NIXLAB_PUSH=y nixlab-keep ../mylab > ../out 2>&1 || { cat ../out; false; }";
      }
      {
        desc = "a NEW age key, in .sops.yaml";
        succeed = lib.concatStringsSep " && " [
          "pub=$(age-keygen -y $HOME/.config/sops/age/keys.txt)"
          "[ \"$pub\" != \"${demoPub}\" ]"
          "grep -qF \"$pub\" ../mylab/.sops.yaml"
        ];
      }
      {
        desc = "nothing in the new lab is encrypted for the demo's key, nor holds it";
        succeed = "! grep -rqF --exclude-dir=.git \"${demoPub}\" ../mylab && [ ! -e ../mylab/age-key.txt ]";
      }
      {
        desc = "its secrets are made afresh: the new key opens them, the demo's doesn't";
        succeed = lib.concatStringsSep " && " [
          "grep -q 'ENC\\[' ../mylab/secrets.yaml"
          "SOPS_AGE_KEY_FILE=$HOME/.config/sops/age/keys.txt sops -d ../mylab/secrets.yaml >/dev/null"
          # (sops also reads the default key file: only the demo's here.)
          "! HOME=/nonexistent XDG_CONFIG_HOME=/nonexistent SOPS_AGE_KEY_FILE=$PWD/age-key.txt sops -d ../mylab/secrets.yaml >/dev/null 2>&1"
          "ls ../mylab/secrets/k8s/*/*.yaml >/dev/null"
        ];
      }
      {
        desc = "your answers are in vars.nix";
        succeed = lib.concatStringsSep " && " [
          "grep -q '^  username = \"egor\";' ../mylab/vars.nix"
          "grep -q '^  timeZone = \"Asia/Almaty\";' ../mylab/vars.nix"
          "grep -q '^  domain = \"home.arpa\";' ../mylab/vars.nix"
          "grep -q '^  lan.subnet = \"192.168.7.0/24\";' ../mylab/vars.nix"
          "grep -q \"^  gitRepository = .${remote}.;\" ../mylab/vars.nix"
        ];
      }
      {
        desc = "the demo's apps, as the tour left them, are in vars.nix (and it still evaluates)";
        succeed = "[ \"$(${appsOf "../mylab"})\" = \"$(${appsOf "."})\" ]";
      }
      {
        desc = "the demo's shape is the default (with Kubernetes, one machine)";
        succeed = "grep -q '^  profile = \"single\";' ../mylab/vars.nix && ! grep -q 'kubernetes.enable = false' ../mylab/vars.nix";
      }
      {
        desc = "demo-only bits are gone: its domain, local git server, VM machine, README and flake";
        succeed = lib.concatStringsSep " && " [
          "! grep -rqF --exclude-dir=.git '${demoVars.domain}' ../mylab"
          "! grep -rqF --exclude-dir=.git '${demoVars.gitRepository}' ../mylab"
          "! grep -rqF --exclude-dir=.git '${demoVars.backups.s3Endpoint}' ../mylab"
          "[ ! -e ../mylab/hosts/${demoVars.nodes.master.hostname} ] && [ ! -e ../mylab/README.md ]"
          "cmp -s ../mylab/flake.nix ${../../template/flake.nix}"
        ];
      }
      {
        desc = "it committed the lab, with a history of its own, and pushed it to the remote";
        succeed = lib.concatStringsSep " && " [
          "[ \"$(git -C ../mylab rev-list --count HEAD)\" = 1 ] && [ -z \"$(git -C ../mylab status --porcelain)\" ]"
          "[ \"$(git -C ../mylab remote get-url origin)\" = ${remote} ]"
          "[ \"$(git -C $TMPDIR/remote.git rev-parse HEAD)\" = \"$(git -C ../mylab rev-parse HEAD)\" ]"
        ];
      }
      {
        desc = "it says how to install your machine";
        succeed = "grep -q 'nixlab add-node <name> root@<its address> --master' ../out";
      }
      {
        desc = "the demo lab itself is left as it was";
        succeed = "cmp -s vars.nix ../demo-vars.before && [ -f age-key.txt ]";
      }
      {
        desc = "without being told to push (no terminal), it never pushes";
        succeed = lib.concatStringsSep " && " [
          "${passwords} | ${answers} NIXLAB_REPO=file://$TMPDIR/remote2.git nixlab-keep ../mylab2 > ../out2 2>&1"
          "[ -z \"$(git -C $TMPDIR/remote2.git for-each-ref)\" ] && ! git -C ../mylab2 remote | grep -q ."
          "grep -q 'Later: git remote add origin' ../out2"
        ];
      }
      {
        desc = "\"lab\" keeps the repository on the lab itself: gitServer on, no gitRepository, nothing pushed";
        succeed = lib.concatStringsSep " && " [
          "${passwords} | ${answers} NIXLAB_REPO=lab NIXLAB_PUSH=y nixlab-keep ../mylab3 > ../out3 2>&1 || { cat ../out3; false; }"
          "grep -q '^  gitServer.enable = true;' ../mylab3/vars.nix && ! grep -q '^  gitRepository = ' ../mylab3/vars.nix"
          "! git -C ../mylab3 remote | grep -q . && grep -q 'offers to point origin there' ../out3"
          "nix-instantiate --eval -E '(import ../mylab3/vars.nix).gitServer.enable' | grep -qx true"
        ];
      }
      {
        desc = "...and the age key already there is kept, with the paper backup pointed to";
        succeed = "grep -q 'nixlab secrets backup-key' ../out2 && grep -qF \"$(age-keygen -y $HOME/.config/sops/age/keys.txt)\" ../mylab2/.sops.yaml";
      }
    ];
  };
}
