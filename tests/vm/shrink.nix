# NixOS VM test of shrinking a cluster to one machine without reinstalling
# the one that stays (docs/adding-nodes.md, "From a cluster to one
# machine"; nixlab shrink): two nodes with Kubernetes run a catalog app
# (tests/catalog/whoami.nix, through extraCatalog: /data in its image,
# /var/lib/whoami natively) with data in its volume, per-app backups to S3
# (an S3 target on a machine of its own, as in grow.nix). Then what
# pushing each of nixlab shrink's two steps does: tmaster switches to the
# lab with kubernetes.runsApps = false (step 1), then, with tworker gone,
# to the one with profile = "single" and Kubernetes off (step 2). Checks
# that:
# - step 1: the app leaves Kubernetes for tmaster, natively (lab-wide: no
#   runtime of its own), its data handed over: the retire Job, then the
#   node's takeover restores it before the app starts
# - step 2: with the other machine gone, tmaster stops k3s and keeps
#   running the app natively with the same data (its takeover has nothing
#   left to take)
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
    # Step 1: kubernetes.runsApps = false, the app natively on the first
    # master.
    native = mkVmLab {
      extraCatalog = ../catalog;
      overrides =
        removeAttrs allLayersOff [ "metallb" ]
        // common
        // twoNodes
        // {
          kubernetes.runsApps = false;
        };
    };
    # Step 2: Kubernetes off, tworker gone, profile = "single".
    one = mkVmLab {
      extraCatalog = ../catalog;
      overrides =
        allLayersOff
        // common
        // {
          profile = "single";
          kubernetes.enable = false;
        };
      replace.nodes.tmaster = soloMaster "192.168.1.2";
    };
  };
  # The app's NixOS module on tmaster, natively.
  nativeModules = map (a: a.nixos) (
    lib.filter (a: a.node == "tmaster" && a.nixos != null) (
      lib.attrValues labs.native.nixidyEnv.config.nixlab.nativeApps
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
  # The systems tmaster switches to (the booted one extended).
  systemOf =
    extendModules: phase:
    (extendModules {
      modules = [
        {
          nixlabTest.phase = phase;
          _module.args = lib.mapAttrs (_: lib.mkForce) (labs.${phase}.specialArgsFor "tmaster");
        }
      ]
      ++ nativeModules;
    }).config.system.build.toplevel;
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
        environment.etc = lib.mkIf (config.nixlabTest.phase == "cluster") {
          "nixlab-test-native".source = systemOf extendModules "native";
          "nixlab-test-one".source = systemOf extendModules "one";
        };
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
          succeed = "readlink -f /etc/nixlab-test-native > /tmp/native-system && readlink -f /etc/nixlab-test-one > /tmp/one-system";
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
      name = "step 1 (kubernetes.runsApps = false): the app leaves Kubernetes for tmaster, with its data";
      steps = [
        {
          desc = "tmaster switches (its takeover waits for the retire Job)";
          succeed = "$(cat /tmp/native-system)/bin/switch-to-configuration test";
          timeout = 1800;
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
          desc = "the takeover restored it (what nixlab shrink checks before step 2)";
          succeed = "cat /run/nixlab/handover/whoami.takeover >&2; grep -c '^whoami takeover restored' /run/nixlab/handover/whoami.takeover >/dev/null";
        }
        {
          desc = "the file written on Kubernetes";
          succeed = "[ \"$(cat ${dataDir}/hello)\" = from-cluster ]";
        }
      ];
    }
    {
      name = "step 2: tworker gone, Kubernetes off, profile = \"single\": one machine, the app and its data still there";
      steps = [
        {
          on = "tworker";
          desc = "tworker leaves";
          succeed = "systemctl stop k3s.service";
          timeout = 300;
        }
        { succeed = "${k} delete node tworker --wait=false"; }
        {
          desc = "tmaster switches to the one-machine system";
          succeed = "$(cat /tmp/one-system)/bin/switch-to-configuration test";
          timeout = 900;
        }
        {
          desc = "no k3s any more";
          fail = "systemctl is-active --quiet k3s.service";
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
      ];
    }
  ];

  onFailure = [
    "journalctl -u nixlab-handover-whoami -u whoami --no-pager | tail -60"
    "cat /run/nixlab/handover/whoami.* 2>&1"
    "${k} get nodes -o wide; ${k} get pods -A -o wide"
    "${k} -n whoami get all,pvc,jobs -o wide 2>&1; ${k} -n whoami logs -l nixlab.dev/handover=retire --all-containers --tail=60 2>&1"
  ];
}
