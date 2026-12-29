# NixOS VM test of shrinking a cluster to one machine without reinstalling
# the one that stays, by changing vars.nix alone (docs/adding-nodes.md,
# "From a cluster to one machine"; modules/size): two nodes with Kubernetes
# run a catalog app (tests/catalog/whoami.nix, through extraCatalog: /data
# in its image, /var/lib/whoami natively) with data in its volume, per-app
# backups to S3 (an S3 target on a machine of its own, as in grow.nix).
# Then tmaster switches to the systems those vars.nix evaluate to, as a
# push would make it (nothing else is done by hand):
# - Kubernetes off but tmaster about to lose its data with it (its system
#   as written, straight away): the check before the switch refuses it;
# - Kubernetes off and tworker gone, but whoami set to run on Kubernetes:
#   the lab holds, nothing moved (k3s and the app where they are, tworker
#   still in the cluster), and the size controller says why;
# - Kubernetes off and tworker gone: the lab shrinks by itself. k3s stays
#   on while the app leaves Kubernetes for tmaster, natively, its data
#   handed over (the retire Job, then the node's takeover); then the size
#   controller drains tworker out of the cluster (it stops its own k3s),
#   turns k3s off on tmaster and switches it to the lab as written: one
#   machine, the app and its data still there.
#
# The new systems are the booted one extended: the app's NixOS module (on
# tmaster only once it runs there natively: mk-nixlab.nix modulesFor) is
# added to them, as a real node's build of those labs has it.
{
  allPodsReady,
  pkgs,
  images,
  k,
  mkVmLab,
  mkVmTest,
  vmNode,
  allLayersOff,
  soloMaster,
  s3,
}:

let
  inherit (pkgs) lib;
  common = {
    backups = {
      target = "s3://homelab-backup@us-east-1/apps";
      s3Endpoint = "http://192.168.1.1:9000";
      apps.enable = true;
    };
    apps.whoami.enable = true;
  };
  twoNodes = {
    nodes = {
      tmaster.address = "192.168.1.2";
      tworker.address = "192.168.1.3";
    };
  };
  labs = {
    # The cluster: profile = "cluster" (MetalLB on by its default), the app
    # on Kubernetes (no runtime of its own).
    cluster = mkVmLab {
      extraCatalog = ../catalog;
      overrides = removeAttrs allLayersOff [ "metallb" ] // common // twoNodes;
    };
    # vars.nix shrinking it: Kubernetes off, tworker gone (profile still
    # "cluster"). It evaluates to the step on its way (modules/size): k3s
    # on, the app natively.
    shrunk = shrunkWith { };
    # The same, with the app set to run on Kubernetes: it holds.
    held = shrunkWith { apps.whoami.runtime = "kubernetes"; };
  };
  shrunkWith =
    extra:
    mkVmLab {
      extraCatalog = ../catalog;
      overrides = lib.recursiveUpdate (
        removeAttrs allLayersOff [ "metallb" ] // common // { kubernetes.enable = false; }
      ) extra;
      replace.nodes.tmaster = soloMaster "192.168.1.2";
    };
  # What each system is made of: its lab, and the app's NixOS module on
  # tmaster when it runs there natively. final: the shrunk lab as written
  # (Kubernetes off), what the size controller switches to.
  phases = {
    inherit (labs) shrunk held;
    final = labs.shrunk.writtenLab;
  };
  nativeModules =
    lab:
    map (a: a.nixos) (
      lib.filter (a: a.node == "tmaster" && a.nixos != null) (
        lib.attrValues lab.nixidyEnv.config.nixlab.nativeApps
      )
    );
  # VolSync (the handover's restic) and the snapshot controller, MetalLB,
  # whoami, and alpine for writing to the volume: on both machines.
  preloaded =
    let
      pick = group: names: map (n: images.${group}.${n}) names;
    in
    pick "vm-app-backups" [
      "volsync"
      "snapshot-controller"
      "alpine"
    ]
    ++ pick "vm-native-app" [
      "whoami"
      "controller"
      "speaker"
      "frr"
      "frr-k8s"
    ];
  # A command in a pod with the app's volume at /data, its output.
  onVolume =
    name: cmd:
    let
      overrides = builtins.toJSON {
        spec = {
          containers = [
            {
              inherit name;
              image = images.vm-app-backups.alpine.ref;
              command = [
                "sh"
                "-c"
                cmd
              ];
              volumeMounts = [
                {
                  name = "data";
                  mountPath = "/data";
                }
              ];
            }
          ];
          volumes = [
            {
              name = "data";
              persistentVolumeClaim.claimName = "whoami-data";
            }
          ];
        };
      };
    in
    ''
      ${k} -n whoami delete pod ${name} --ignore-not-found --wait >/dev/null
      ${k} -n whoami run ${name} --image=${images.vm-app-backups.alpine.ref} --restart=Never --overrides=${lib.escapeShellArg overrides} >/dev/null
      phase=""
      for _ in $(seq 150); do
        phase=$(${k} -n whoami get pod ${name} -o jsonpath='{.status.phase}')
        case "$phase" in Succeeded | Failed) break ;; esac
        sleep 2
      done
      if [ "$phase" != Succeeded ]; then
        echo "pod ${name}: $phase" >&2
        ${k} -n whoami describe pod ${name} >&2 || true
      fi
      ${k} -n whoami logs ${name}'';
  dataDir = "/var/lib/private/whoami";
  # The systems tmaster switches to (the booted one extended). The shrunk
  # one's size controller switches to the final one (switch-to-configuration
  # test: the VM's boot loader isn't nixlab's).
  systemOf =
    extendModules: phase:
    (extendModules {
      modules = [
        {
          nixlabTest.phase = phase;
          _module.args = lib.mapAttrs (_: lib.mkForce) (phases.${phase}.specialArgsFor "tmaster");
          nixlab.size = lib.mkIf (phase == "shrunk") {
            finalSystem = lib.mkForce (systemOf extendModules "final");
            switchAction = "test";
          };
        }
      ]
      ++ nativeModules phases.${phase};
    }).config.system.build.toplevel;
  status = "/var/lib/nixlab/size/status";
in
mkVmTest {
  name = "nixlab-shrink";
  node =
    { config, extendModules, ... }:
    {
      imports = [
        (vmNode labs.cluster "tmaster" {
          memory = 4096;
          cores = 4;
          diskSize = 8192;
          persist = 8192;
          images = preloaded;
        })
      ];
      options.nixlabTest.phase = lib.mkOption {
        type = lib.types.str;
        default = "cluster";
      };
      config = {
        _module.args = lib.mapAttrs (_: lib.mkDefault) (labs.cluster.specialArgsFor "tmaster");
        # Preloaded images keep only their tag (no internet to resolve digests).
        modules.k8s.stripImageDigests = true;
        system.switch.enable = true;
        environment.etc = lib.mkIf (config.nixlabTest.phase == "cluster") (
          lib.mapAttrs' (
            phase: _: lib.nameValuePair "nixlab-test-${phase}" { source = systemOf extendModules phase; }
          ) phases
        );
      };
    };

  extraNodes = {
    # The machine that leaves.
    tworker = {
      imports = [
        (vmNode labs.cluster "tworker" {
          cores = 2;
          persist = 6144;
          images = preloaded;
        })
      ];
      _module.args = labs.cluster.specialArgsFor "tworker";
      modules.k8s.stripImageDigests = true;
    };
    # The S3 target (s3.nix), up and set up before tmaster boots.
    s3 = s3.node;
  };
  startFirst = s3.ready;

  subtests = [
    {
      name = "a cluster: the app on Kubernetes, with data in its volume";
      steps = [
        {
          waitForUnit = "k3s.service";
          timeout = 900;
        }
        {
          desc = "the systems it may switch to (its /etc/nixlab-test-* go with the first switch)";
          succeed = "for p in final held shrunk; do readlink -f /etc/nixlab-test-$p > /tmp/$p-system; done";
        }
        {
          on = "tworker";
          waitForUnit = "k3s.service";
          timeout = 900;
        }
        {
          desc = "both nodes are Ready";
          waitUntil = "[ \"$(${k} get nodes --no-headers | grep -cw Ready)\" = 2 ]";
          timeout = 900;
        }
        {
          waitUntil = "${k} -n whoami rollout status deploy/whoami --timeout=10s";
          timeout = 900;
        }
        {
          succeed = onVolume "writer" "echo from-cluster > /data/hello";
          timeout = 400;
        }
        {
          succeed = "[ \"$(${onVolume "reader" "cat /data/hello"})\" = from-cluster ]";
          timeout = 400;
        }
      ];
    }
    (allPodsReady { })
    {
      name = "Kubernetes off at once, with the app's data still on it: refused before the switch";
      steps = [
        {
          desc = "the check before the switch names the app";
          succeed = "if out=$($(cat /tmp/final-system)/bin/switch-to-configuration test 2>&1); then exit 1; fi; echo \"$out\" >&2; echo \"$out\" | grep -c 'still runs Kubernetes, with these apps. data on it: whoami' >/dev/null";
          timeout = 300;
        }
        { succeed = "systemctl is-active --quiet k3s.service"; }
      ];
    }
    {
      name = "Kubernetes off and tworker gone, but the app set to run on Kubernetes: it holds, nothing moved";
      steps = [
        {
          succeed = "$(cat /tmp/held-system)/bin/switch-to-configuration test";
          timeout = 900;
        }
        {
          desc = "the size controller says why";
          waitUntil = "grep -c '^hold These apps are set to run on Kubernetes: whoami' ${status} >/dev/null";
          timeout = 600;
        }
        { succeed = "cat ${status} >&2; grep -cx 'phase held' ${status} >/dev/null"; }
        {
          desc = "k3s, the app and tworker stay where they are";
          succeed = "systemctl is-active --quiet k3s.service && ${k} -n whoami rollout status deploy/whoami --timeout=60s";
          timeout = 120;
        }
        { succeed = "[ \"$(${k} get nodes --no-headers | grep -cw Ready)\" = 2 ]"; }
        { fail = "systemctl is-active --quiet whoami.service"; }
        {
          succeed = "[ \"$(${onVolume "reader-held" "cat /data/hello"})\" = from-cluster ]";
          timeout = 400;
        }
      ];
    }
    {
      name = "Kubernetes off and tworker gone: the lab shrinks by itself, the app and its data on tmaster";
      steps = [
        {
          desc = "tmaster switches to what vars.nix evaluates to (its takeover waits for the retire Job)";
          succeed = "$(cat /tmp/shrunk-system)/bin/switch-to-configuration test";
          timeout = 1800;
        }
        {
          desc = "k3s stays on meanwhile";
          succeed = "systemctl is-active --quiet k3s.service";
        }
        {
          desc = "the retire Job handed the volume over";
          waitUntil = "[ \"$(${k} -n whoami get jobs -l nixlab.dev/handover=retire -o jsonpath='{.items[0].status.succeeded}')\" = 1 ]";
          timeout = 900;
        }
        {
          waitForUnit = "whoami.service";
          timeout = 900;
        }
        {
          desc = "the takeover restored it";
          succeed = "cat /run/nixlab/handover/whoami.takeover >&2; grep -c '^whoami takeover restored' /run/nixlab/handover/whoami.takeover >/dev/null";
        }
        {
          on = "tworker";
          desc = "then tworker, out of vars.nix, is drained and stops its own k3s";
          waitUntil = "! systemctl is-active --quiet k3s.service";
          timeout = 1200;
        }
        {
          desc = "and Kubernetes turns off on tmaster: it switches to the lab as written";
          waitUntil = "[ -e /var/lib/nixlab/size/kubernetes-off ] && [ \"$(readlink -f /run/current-system)\" = \"$(cat /tmp/final-system)\" ]";
          timeout = 1200;
        }
        {
          desc = "no k3s any more";
          waitUntil = "! systemctl is-active --quiet k3s.service";
          timeout = 300;
        }
        {
          waitForUnit = "whoami.service";
          timeout = 600;
        }
        {
          desc = "the same data, its takeover with nothing left to take";
          succeed = "[ \"$(cat ${dataDir}/hello)\" = from-cluster ] && cat /run/nixlab/handover/whoami.takeover >&2 && grep -cE '^whoami takeover (ok|restored)' /run/nixlab/handover/whoami.takeover >/dev/null";
          timeout = 600;
        }
        {
          desc = "the size controller says it's one machine now";
          waitUntil = "grep -cx 'phase final' ${status} >/dev/null && grep -c '^done one machine: Kubernetes is off here' ${status} >/dev/null";
          timeout = 300;
        }
      ];
    }
  ];

  onFailure = [
    "cat ${status} 2>&1; journalctl -u nixlab-size --no-pager | tail -60"
    "journalctl -u nixlab-handover-whoami -u whoami --no-pager | tail -60"
    "cat /run/nixlab/handover/whoami.* 2>&1"
    "${k} get nodes -o wide; ${k} get pods -A -o wide"
    "${k} -n whoami get all,pvc,jobs -o wide 2>&1; ${k} -n whoami logs -l nixlab.dev/handover=retire --all-containers --tail=60 2>&1"
    {
      on = "tworker";
      cmd = "journalctl -u nixlab-size-leave -u k3s --no-pager | tail -40";
    }
  ];
}
