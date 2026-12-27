# nixlab eject (tools/ops/eject.nix, lib/build/ejected.nix, docs/eject.md):
# - eject: the tool in the sandbox, on a fake lab repository (a fake
#   nixlab source, render and apps data): the ejected flake has no nixlab
#   input nor reference, its lock is yours without nixlab, the README names
#   the data, backups and secrets, nothing is decrypted (a sops that would
#   decrypt is on PATH and never runs), a plaintext secrets file and a
#   directory that isn't empty are refused, and --dry-run writes nothing;
# - eject-evaluates: an ejected lab's machines, built from exactly the
#   files eject copies of nixlab (lib/build/eject-platform.nix), evaluate,
#   and to the very same system as the lab's own (one native machine,
#   without Kubernetes).
{
  inputs,
  lib,
  pkgs,
  baseVars,
  s3AppBackups,
  mkTools,
  testLib,
  testLabArgs,
  variants,
  labs,
  expect,
  is,
}:

let
  inherit
    (mkTools {
      vars = lib.recursiveUpdate baseVars { backups = s3AppBackups; };
    })
    eject
    ;

  # A lab's lock: nixlab and its inputs, two of them following its nixpkgs
  # (one of those through nixlab: the path eject shortens), one input
  # followed to nothing, and one of your own.
  lock = pkgs.writeText "flake.lock" (
    builtins.toJSON {
      version = 7;
      root = "root";
      nodes = {
        root.inputs = {
          nixlab = "nixlab";
          mine = "mine";
        };
        mine = {
          locked = {
            type = "github";
            owner = "someone";
            repo = "mine";
            rev = "1111111111111111111111111111111111111111";
            narHash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
          };
          original = {
            type = "github";
            owner = "someone";
            repo = "mine";
          };
          inputs.nixpkgs = [
            "nixlab"
            "nixpkgs"
          ];
        };
        nixlab = {
          locked = {
            type = "github";
            owner = "nixlab-sh";
            repo = "nixlab";
            rev = "2222222222222222222222222222222222222222";
            narHash = "sha256-BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=";
          };
          original = {
            type = "github";
            owner = "nixlab-sh";
            repo = "nixlab";
            ref = "v9.9.9";
          };
          inputs = {
            nixpkgs = "nixpkgs";
            disko = "disko";
            impermanence = "impermanence";
          };
        };
        nixpkgs = {
          locked = {
            type = "github";
            owner = "nixos";
            repo = "nixpkgs";
            rev = "3333333333333333333333333333333333333333";
            narHash = "sha256-CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC=";
          };
          original = {
            type = "github";
            owner = "nixos";
            repo = "nixpkgs";
            ref = "nixos-unstable";
          };
        };
        disko = {
          locked = {
            type = "github";
            owner = "nix-community";
            repo = "disko";
            rev = "4444444444444444444444444444444444444444";
            narHash = "sha256-DDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD=";
          };
          original = {
            type = "github";
            owner = "nix-community";
            repo = "disko";
          };
          inputs.nixpkgs = [
            "nixlab"
            "nixpkgs"
          ];
        };
        impermanence = {
          locked = {
            type = "github";
            owner = "nix-community";
            repo = "impermanence";
            rev = "5555555555555555555555555555555555555555";
            narHash = "sha256-EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE=";
          };
          original = {
            type = "github";
            owner = "nix-community";
            repo = "impermanence";
          };
          inputs = {
            nixpkgs = [
              "nixlab"
              "nixpkgs"
            ];
            home-manager = [ ];
          };
        };
      };
    }
  );
  data = pkgs.writeText "apps.json" (
    builtins.toJSON {
      native.whoami = {
        name = "whoami";
        node = "tmaster";
        state = [ "/var/lib/whoami" ];
        nativeDirs."/var/lib/whoami" = "/var/lib/private/whoami";
      };
      kubernetes.vaultwarden = {
        namespace = "vaultwarden";
        volumes = [
          {
            path = "/data";
            claim = "vaultwarden-data";
          }
        ];
      };
    }
  );
  # Encrypted as sops writes it: values ENC[...], and its metadata.
  encrypted = ''
    k3s_token: ENC[AES256_GCM,data:abc,iv:def,tag:ghi,type:str]
    sops:
        age:
            - recipient: age1test
    mac: ENC[AES256_GCM,data:jkl,iv:mno,tag:pqr,type:str]
  '';
  # A sops that would decrypt: it writes the plaintext marker anywhere it's
  # asked to, and says it ran. eject must never call it.
  fakeSops = pkgs.writeShellScriptBin "sops" ''
    echo ran >> "$HOME/sops-ran"
    echo "k3s_token: PLAINTEXT-MARKER"
  '';
in
{
  eject = testLib.mkSandboxTest {
    name = "eject";
    runtimeInputs = [
      eject
      fakeSops
      pkgs.git
      pkgs.jq
    ];
    setup = ''
      export NIXLAB_APPS_DATA=${data}
      export NIXLAB_PLATFORM_SRC=$TMPDIR/platform NIXLAB_RENDER=$TMPDIR/render
      mkdir -p "$NIXLAB_PLATFORM_SRC"/{catalog,lib/build,modules,pins,tools} "$NIXLAB_RENDER/apps"
      echo MIT >"$NIXLAB_PLATFORM_SRC/LICENSE"
      echo '{ inputs }: args: { }' >"$NIXLAB_PLATFORM_SRC/lib/build/ejected.nix"
      echo '{ }' >"$NIXLAB_PLATFORM_SRC/tools/cli.nix"
      echo 'kind: Deployment' >"$NIXLAB_RENDER/apps/whoami.yaml"

      mkdir repo && cd repo
      git init -q
      cat >flake.nix <<'EOF'
      {
        inputs.nixlab.url = "github:nixlab-sh/nixlab/v9.9.9";
        outputs = { nixlab, ... }: nixlab.lib.mkFlake { src = ./.; };
      }
      EOF
      cp ${lock} flake.lock
      echo '{ }' >vars.nix
      printf '%s' ${lib.escapeShellArg encrypted} >secrets.yaml
      mkdir -p secrets/k8s/app hosts/tmaster .github/workflows
      printf '%s' ${lib.escapeShellArg encrypted} >secrets/k8s/app/app.yaml
      echo 'creation_rules: []' >.sops.yaml
      echo '{ }' >hosts/tmaster/hardware-configuration.nix
      echo '{ extends: ["github>nixlab-sh/nixlab//renovate/default.json5"] }' >renovate.json5
      echo 'name: CI' >.github/workflows/ci.yml
      git add -A
      echo untracked >untracked.txt
    '';
    steps = [
      {
        desc = "no directory: usage, exit 2";
        succeed = ''
          status=0; nixlab-eject >out 2>&1 || status=$?
          [ "$status" = 2 ] && grep -qF usage: out
        '';
      }
      {
        desc = "--dry-run: says what, writes nothing";
        succeed = ''
          nixlab-eject ../dry --dry-run >out 2>&1
          [ ! -e ../dry ]
          grep -qF 'nothing written' out
          grep -qF 'nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";' out
        '';
      }
      {
        desc = "ejects: the flake, the lock, nixlab's source, your files, the manifests, the README";
        succeed = ''
          nixlab-eject ../out
          for f in flake.nix flake.lock README.md vars.nix secrets.yaml .sops.yaml secrets/k8s/app/app.yaml \
            hosts/tmaster/hardware-configuration.nix platform/LICENSE platform/lib/build/ejected.nix \
            platform/tools/cli.nix manifests/apps/whoami.yaml; do
            [ -e "../out/$f" ] || { echo "missing: $f"; exit 1; }
          done
        '';
      }
      {
        desc = "the flake and its lock: no nixlab input, nor any nixlab reference";
        succeed = ''
          if grep -ni nixlab ../out/flake.nix ../out/flake.lock; then exit 1; fi
          grep -qF 'import ./platform/lib/build/ejected.nix' ../out/flake.nix
        '';
      }
      {
        desc = "the flake's inputs: nixlab's and yours, with their follows, the lock's revisions kept";
        succeed = ''
          f=../out/flake.nix
          grep -qF 'nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";' $f
          grep -qF 'url = "github:nix-community/disko";' $f
          grep -qF 'inputs.nixpkgs.follows = "nixpkgs";' $f
          grep -qF 'inputs.home-manager.follows = "";' $f
          grep -qF 'url = "github:someone/mine";' $f
          l=../out/flake.lock
          [ "$(jq -r '.nodes.root.inputs | keys | join(" ")' $l)" = "disko impermanence mine nixpkgs" ]
          [ "$(jq -c '.nodes.disko.inputs.nixpkgs' $l)" = '["nixpkgs"]' ]
          [ "$(jq -c '.nodes.mine.inputs.nixpkgs' $l)" = '["nixpkgs"]' ]
          [ "$(jq -r '.nodes.nixpkgs.locked.rev' $l)" = 3333333333333333333333333333333333333333 ]
          [ "$(jq '.nodes | has("nixlab")' $l)" = false ]
        '';
      }
      {
        desc = "the README: deploying, each app's data, the restic repositories, the secrets, what stops working";
        succeed = ''
          r=../out/README.md
          grep -qF 'nixos-rebuild switch --flake .#tmaster' $r
          grep -qF '/var/lib/private/whoami' $r
          grep -qF 'claim `vaultwarden-data`' $r
          grep -qF 'restic -r s3:' $r
          grep -qF '`secrets.yaml`' $r
          grep -qF 'sops -d' $r
          grep -qF 'What stops working' $r
          grep -qF 'v9.9.9 2222222222222222222222222222222222222222' $r
        '';
      }
      {
        desc = "nothing decrypted: sops never ran, the secrets are byte for byte the encrypted ones";
        succeed = ''
          [ ! -e "$HOME/sops-ran" ]
          if grep -rF PLAINTEXT-MARKER ../out; then exit 1; fi
          cmp secrets.yaml ../out/secrets.yaml
          cmp secrets/k8s/app/app.yaml ../out/secrets/k8s/app/app.yaml
        '';
      }
      {
        desc = "left behind: nixlab's Renovate preset and CI, untracked files; the README lists them";
        succeed = ''
          [ ! -e ../out/renovate.json5 ] && [ ! -e ../out/.github ] && [ ! -e ../out/untracked.txt ]
          grep -qF '`renovate.json5`' ../out/README.md
          grep -qF '`.github`' ../out/README.md
        '';
      }
      {
        desc = "a directory that isn't empty: refused";
        succeed = ''
          status=0; nixlab-eject ../out >out 2>&1 || status=$?
          [ "$status" = 1 ] && grep -qF "isn't empty" out
        '';
      }
      {
        desc = "a secrets file in plain text: refused, nothing written";
        succeed = ''
          echo 'k3s_token: PLAINTEXT-MARKER' >secrets.yaml
          status=0; nixlab-eject ../plain >out 2>&1 || status=$?
          git checkout -q secrets.yaml
          [ "$status" = 1 ] && grep -qF 'secrets.yaml: not SOPS-encrypted' out
          [ ! -e ../plain ]
          if grep -F PLAINTEXT-MARKER out; then exit 1; fi
        '';
      }
    ];
  };

  eject-evaluates =
    let
      platform = lib.fileset.toSource {
        root = ../..;
        fileset = lib.fileset.unions (map (p: ../.. + "/${p}") (import ../../lib/build/eject-platform.nix));
      };
      variant = variants.no-kubernetes;
      ejected = import "${platform}/lib/build/ejected.nix" { inherit inputs; } (
        {
          src = ../../template;
          appsDir = null;
          pinsDir = null;
        }
        // testLabArgs variant
      );
      lab = labs.no-kubernetes;
      toplevel = c: c.config.system.build.toplevel.drvPath;
    in
    expect "eject-evaluates" [
      (is (
        lib.attrNames ejected.nixosConfigurations == lib.attrNames lab.nixosConfigurations
      ) "one nixosConfigurations.<node> per node")
      (is (lib.all (n: toplevel ejected.nixosConfigurations.${n} == toplevel lab.nixosConfigurations.${n})
        (lib.attrNames lab.nixosConfigurations)
      ) "each node evaluates, from the copied source alone, to the lab's own system")
    ];
}
