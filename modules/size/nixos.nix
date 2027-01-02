# The lab's size on the nodes (./plan.nix says what it is):
# - the size controller, on the first master (nixlab-size, every minute):
#   drains the machines that left vars.nix out of the cluster (Longhorn's
#   replicas off them first, its volumes healthy, etcd's member removed for
#   a master), and says which machines in vars.nix haven't joined yet.
#   What holds it, and what it waits for, it writes to
#   /var/lib/nixlab/size/status (nixlab status, nixlab doctor);
# - a lab written as one machine without Kubernetes with
#   kubernetes.retire (phase "final") carries its transition, like a
#   specialisation ($out/nixlab-size-transition: the same lab as a cluster
#   with k3s on). The machine picks one from its live state before either
#   activates (its switch-to-configuration at every switch, wrapped here;
#   nixlab-size-select at boot): while k3s here still holds the cluster's
#   state (no /var/lib/nixlab/size/kubernetes-off yet), the transition. There the controller waits for every app's
#   takeover, drains the machines that left, then marks Kubernetes off,
#   stops k3s and its pods, and switches back to the lab as written, which
#   stays from then on;
# - on every node with k3s, its way out (nixlab-size-leave): once the
#   controller marks it as having left (the node's annotation
#   nixlab.dev/leave), it stops its k3s (until its next boot: a machine
#   can't power itself off);
# - without Kubernetes and with no transition (no kubernetes.retire), the
#   check before every switch: never off while k3s still runs here with an
#   app's data not yet handed back to it.
{
  nixlab.modules.nixos.size =
    {
      lib,
      config,
      pkgs,
      ...
    }:

    let
      inherit (lib) mkOption types mkIf;
      inherit (config.nixlab.top) lab;
      inherit (lab) size settings;
      nodesLib = lab.library.nodes;
      host = config.networking.hostName;
      first = nodesLib.firstMaster settings;
      isFirst = first != null && first.hostname == host;
      primary = nodesLib.primaryMaster settings;
      k3s = config.services.k3s.enable;
      master = config.modules.k3s.master or false;
      cfg = config.nixlab.size;
      dir = "/var/lib/nixlab/size";
      off = "${dir}/kubernetes-off";
      controller = isFirst && (k3s || size.phase == "final");
      transition = isFirst && size.phase == "final" && cfg.transitionSystem != null;
      # Where the transition is told which system to switch back to.
      finalFile = "/run/nixlab/size/final";
      ops = import ./ops.nix;
      # What the controller acts on (./plan.nix, as mkNixlab evaluated it).
      plan = pkgs.writeText "nixlab-size.json" (
        builtins.toJSON {
          inherit (size)
            phase
            holds
            movers
            nodes
            longhorn
            ;
          inherit host;
          action = cfg.switchAction;
        }
      );
      sizeController = pkgs.writeShellApplication {
        name = "nixlab-size";
        runtimeInputs = with pkgs; [
          kubectl
          jq
          coreutils
          gnugrep
          gnused
          gawk
          etcd
          config.systemd.package
          config.nix.package
        ];
        text = ''
          plan=${plan}
          dir=${dir}
          off=${off}
          export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
          # (etcd_on's sudo, as root.)
          export PATH="$PATH:/run/wrappers/bin"
          mkdir -p "$dir"
          phase=$(jq -r .phase "$plan")
          host=$(jq -r .host "$plan")
          action=$(jq -r .action "$plan")
          longhorn=$(jq -r .longhorn "$plan")
          lines=()
          say() { lines+=("$*"); echo "$*"; }
          # The machines vars.nix has now, and every one it ever had here
          # (known): only those that were in it and left are taken out,
          # never one that joined before vars.nix here lists it.
          mapfile -t keep < <(jq -r '.nodes[]' "$plan")
          touch "$dir/known"
          mapfile -t known <"$dir/known"
          printf '%s\n' "''${known[@]}" "''${keep[@]}" | sed '/^$/d' | sort -u >"$dir/known.tmp"
          mv "$dir/known.tmp" "$dir/known"
          mapfile -t known <"$dir/known"
          # The status, written whole (nixlab status reads it over SSH).
          finish() {
            { printf 'phase %s\ntime %s\n' "$phase" "$(date +%s)"; printf '%s\n' "''${lines[@]}"; } >"$dir/status.tmp"
            mv "$dir/status.tmp" "$dir/status"
            exit 0
          }
          # ops.nix asks the cluster through kube and on: here, this machine.
          kube() { eval "kubectl $2"; }
          on() { eval "$2"; }
          ${ops.shell}
          self=${lib.escapeShellArg host}

          # The lab as written (Kubernetes off), once every app is here: the
          # system that switched here (nixlab-size-select), else the boot one.
          select_final() {
            local final
            final=$(cat ${finalFile} 2>/dev/null || readlink -f /nix/var/nix/profiles/system)
            [[ -e $final/nixlab-size-transition ]] || { say "hold no system without Kubernetes to switch to (${finalFile}): nixlab upgrade"; return 0; }
            [[ "$(readlink -f /run/current-system)" != "$(readlink -f "$final")" ]] || return 0
            say "step $host switches to the lab as written: one machine, without Kubernetes"
            # k3s doesn't stop its pods (KillMode=process): they go with it.
            systemctl kill --signal=SIGKILL k3s.service 2>/dev/null || true
            systemctl stop k3s.service 2>/dev/null || true
            for c in /sys/fs/cgroup/kubepods /sys/fs/cgroup/kubepods.slice; do
              if [[ -e $c/cgroup.kill ]]; then echo 1 >"$c/cgroup.kill" || true; fi
            done
            systemd-run --unit="nixlab-size-switch-$(date +%s)" --collect --no-block "$final/bin/switch-to-configuration" "$action"
          }

          # One node out of the cluster, a step per run: 0 once it's gone.
          leave() {
            local h=$1 ready role n unsafe members member pvs
            ready=$(node_ready "$self" "$h") || { say "wait couldn't ask the cluster about $h"; return 1; }
            [[ -n $ready ]] || return 0
            role=$(kubectl get node "$h" -o jsonpath='{.metadata.labels.node-role\.kubernetes\.io/control-plane}' || true)
            # Without Longhorn, a volume on its disk goes with it.
            if [[ $phase != shrinking && $longhorn != true ]]; then
              pvs=$(kubectl get pv -o json | jq -r --arg h "$h" '.items[]
                | select(.status.phase == "Bound")
                | select(any(.spec.nodeAffinity.required.nodeSelectorTerms[]?.matchExpressions[]?; .key == "kubernetes.io/hostname" and ((.values // []) | index($h))))
                | .spec.claimRef.namespace + "/" + .spec.claimRef.name')
              if [[ -n $pvs ]]; then
                say "hold $h left vars.nix, but these volumes live on its own disk (no Longhorn), and their data would go with it: $(paste -sd' ' <<<"$pvs"). Move them first (an app's runtime switch with per-app backups, or nixlab backup and restore), or put $h back in vars.nix"
                return 1
              fi
            fi
            say "step $h left vars.nix: it leaves the cluster"
            kubectl cordon "$h" >/dev/null || { say "wait couldn't cordon $h"; return 1; }
            if [[ $longhorn == true ]]; then
              if [[ $ready == True ]]; then
                kubectl -n longhorn-system patch nodes.longhorn.io "$h" --type merge -p '{"spec":{"allowScheduling":false,"evictionRequested":true}}' >/dev/null 2>&1 || true
                n=$(longhorn_on "$self" "$h") || n="?"
                if [[ $n != 0 ]]; then say "wait $n Longhorn replica(s) still on $h: they move to the other nodes first"; return 1; fi
              else
                unsafe=$(longhorn_unsafe "$self" "$h") || { say "wait couldn't ask Longhorn about $h's replicas"; return 1; }
                if [[ -n $unsafe ]]; then
                  say "hold $h is down, and these volumes have no healthy replica anywhere else: $(paste -sd' ' <<<"$unsafe"). Bring $h back (nixlab wake, or power it on), or restore them from a backup (nixlab restore)"
                  return 1
                fi
              fi
            fi
            if ! kubectl drain "$h" --ignore-daemonsets --delete-emptydir-data --timeout=300s >/dev/null 2>&1 && [[ $ready == True ]]; then
              say "hold $h won't drain (a PodDisruptionBudget, or a pod that won't stop: kubectl drain $h shows which): it stays cordoned, and this is tried again"
              return 1
            fi
            if [[ $longhorn == true ]] && [[ -n "$(kubectl -n longhorn-system get volumes.longhorn.io -o json | jq -r '.items[] | select(.status.state == "attached" and .status.robustness != "healthy") | .metadata.name')" ]]; then
              say "wait Longhorn's volumes rebuild their replicas before $h goes"
              return 1
            fi
            # A master leaves etcd while every other member is still up
            # (etcd needs a majority of its current members).
            if [[ $role == true ]]; then
              members=$(etcd_members "$self") || { say "wait couldn't list etcd's members (etcdctl) before $h leaves"; return 1; }
              member=$(etcd_member_of "$h" <<<"$members")
              if [[ -n $member ]]; then
                etcd_on "$self" "member remove $member" >/dev/null || { say "hold couldn't remove $h from etcd (etcdctl member remove $member)"; return 1; }
              fi
            fi
            # It stops its own k3s once it reads this (nixlab-size-leave).
            kubectl annotate node "$h" nixlab.dev/leave=true --overwrite >/dev/null || { say "wait couldn't mark $h as leaving"; return 1; }
            if [[ $ready == True ]]; then
              say "wait $h stops its k3s (it reads that it left within a minute; a node on an older nixlab: systemctl stop k3s there)"
              return 1
            fi
            kubectl delete node "$h" --ignore-not-found >/dev/null || { say "wait couldn't delete the node $h"; return 1; }
            if [[ $longhorn == true ]]; then kubectl -n longhorn-system delete nodes.longhorn.io "$h" --ignore-not-found >/dev/null 2>&1 || true; fi
            say "done $h left the cluster: power it off or wipe it (it can't do that itself)"
            return 1
          }

          case "$phase" in
            held)
              mapfile -t holds < <(jq -r '.holds[]' "$plan")
              for h in "''${holds[@]}"; do say "hold $h"; done
              say "wait the lab stays as it was, Kubernetes and the apps where they are, until vars.nix says how they come along"
              finish ;;
            final)
              if [[ -e $off ]]; then
                say "done one machine: Kubernetes is off here since $(date -d "@$(stat -c %Y "$off")" '+%F %R')"
                say "done the shrink finished: remove kubernetes.retire = true from vars.nix (nixlab doctor --fix does), and the lab stops carrying its last cluster step"
              elif [[ -d /var/lib/rancher/k3s/server ]]; then
                say "wait Kubernetes still holds the cluster here: the lab goes through its last cluster step (size-transition) to hand the apps back"
              else
                say "done one machine, without Kubernetes"
              fi
              finish ;;
            steady) rm -f "$off" ;;
            shrinking) if [[ -e $off ]]; then select_final; finish; fi ;;
          esac

          if ! kubectl get --raw /readyz >/dev/null 2>&1; then say "wait the cluster's API doesn't answer yet"; finish; fi

          # Shrinking: every app back here with its data, first.
          if [[ $phase == shrinking ]]; then
            pending=() failing=()
            mapfile -t movers < <(jq -r '.movers[]' "$plan")
            for app in "''${movers[@]}"; do
              state=$(cut -d' ' -f3 "/run/nixlab/handover/$app.takeover" 2>/dev/null || true)
              case "$state" in
                ok | restored) ;;
                conflict | failed) failing+=("$app ($state)") ;;
                *) pending+=("$app (''${state:-not started})") ;;
              esac
            done
            if [[ ''${#failing[@]} -gt 0 ]]; then
              say "hold these apps' handovers failed: ''${failing[*]} (journalctl -u nixlab-handover-<app>): Kubernetes, with their data, stays until they're done"
              finish
            fi
            if [[ ''${#pending[@]} -gt 0 ]]; then
              say "wait the apps come back to $host with their data: ''${pending[*]}"
              finish
            fi
            [[ ''${#movers[@]} == 0 ]] || say "done every app runs on $host with its data"
          fi

          # The machines that left vars.nix, one at a time.
          mapfile -t present < <(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
          strangers=()
          for h in "''${present[@]}"; do
            for k in "''${keep[@]}"; do [[ $k != "$h" ]] || continue 2; done
            was=0
            for k in "''${known[@]}"; do [[ $k != "$h" ]] || was=1; done
            if [[ $was == 0 ]]; then strangers+=("$h"); continue; fi
            leave "$h" || finish
          done
          if [[ ''${#strangers[@]} -gt 0 ]]; then
            say "wait in the cluster, but not in vars.nix as $host has it: ''${strangers[*]}. A machine just added comes with $host's next upgrade; one to take out: nixlab remove-node"
          fi

          if [[ $phase == shrinking ]]; then
            # Never off while a machine this lab never listed is still in
            # the cluster (its k3s, and whatever it holds, left behind).
            if [[ ''${#strangers[@]} -gt 0 ]]; then
              say "hold Kubernetes stays on on $host while these are in the cluster but were never in vars.nix here: ''${strangers[*]}. Take each out first (nixlab remove-node, or kubectl delete node <name> once its k3s is off), and the shrink goes on"
              finish
            fi
            touch "$off"
            say "step Kubernetes turns off on $host: k3s, Longhorn and MetalLB stop"
            select_final
            finish
          fi

          joining=()
          for k in "''${keep[@]}"; do
            for h in "''${present[@]}"; do [[ $k != "$h" ]] || continue 2; done
            joining+=("$k")
          done
          if [[ ''${#joining[@]} -gt 0 ]]; then
            say "wait not in the cluster yet: ''${joining[*]}. Install each (the USB stick, or nixlab add-node): it joins by itself"
          elif [[ ''${#strangers[@]} == 0 ]]; then
            say "done every machine in vars.nix is in the cluster"
          fi
          finish
        '';
      };
    in
    {
      options.nixlab.size = {
        transitionSystem = mkOption {
          type = types.nullOr types.package;
          default = size.transitionFor host;
          defaultText = lib.literalMD "this node's system in the lab's transition (./plan.nix), when it has one; else null";
          description = "The lab's last cluster step on its way to one machine without Kubernetes (nixlab-size-transition), which this system switches to while k3s here still holds the cluster's state.";
        };
        switchAction = mkOption {
          type = types.enum [
            "switch"
            "test"
          ];
          default = "switch";
          description = "How the size switches go between the lab as written and its transition: switch, or test (the VM tests).";
        };
      };

      config = lib.mkMerge [
        (mkIf controller {
          systemd.services.nixlab-size = {
            description = "nixlab: the lab's size, as vars.nix says";
            after = [
              "k3s.service"
              "network-online.target"
            ];
            wants = [ "network-online.target" ];
            serviceConfig = {
              Type = "oneshot";
              ExecStart = lib.getExe sizeController;
            };
          };
          systemd.timers.nixlab-size = {
            wantedBy = [ "timers.target" ];
            # (OnActiveSec: soon after a switch that adds it, too.)
            timerConfig = {
              OnActiveSec = "30s";
              OnBootSec = "1min";
              OnUnitActiveSec = "1min";
            };
          };
          nixlab.persist.directories.${dir} = { };
        })

        # Every node's way out: its own Node, read through the primary
        # master (a master that already left etcd can't ask its own API).
        (mkIf k3s {
          systemd.services.nixlab-size-leave = {
            description = "nixlab: leave the cluster once this machine is out of vars.nix";
            after = [ "k3s.service" ];
            path = [
              pkgs.kubectl
              config.systemd.package
            ];
            serviceConfig.Type = "oneshot";
            script = ''
              v=$(kubectl --kubeconfig ${
                if master then
                  "/etc/rancher/k3s/k3s.yaml"
                else
                  "/var/lib/rancher/k3s/agent/k3scontroller.kubeconfig"
              } --server https://${
                primary.address or primary.hostname
              }:6443 get node ${host} -o jsonpath='{.metadata.annotations.nixlab\.dev/leave}' 2>/dev/null) || exit 0
              [ "$v" = true ] || exit 0
              echo "This machine left the lab (it's no longer in vars.nix): k3s stops until its next boot. Power it off or wipe it."
              systemctl mask --runtime --now k3s.service
            '';
          };
          systemd.timers.nixlab-size-leave = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnActiveSec = "1min";
              OnBootSec = "2min";
              OnUnitActiveSec = "1min";
            };
          };
        })

        # The lab as written, carrying its transition, picks one at every
        # switch (its switch-to-configuration) and boot (nixlab-size-select:
        # at a switch it finds the choice made already).
        (mkIf transition {
          # Which of the two a switch activates is decided before either
          # activates (never from inside an activation, which holds the
          # switch's lock): this system's switch-to-configuration, whoever
          # runs it (an upgrade, comin, nixlab upgrade), goes to the
          # transition while k3s here still holds the cluster.
          system.systemBuilderCommands = lib.mkAfter ''
            ln -s ${cfg.transitionSystem} $out/nixlab-size-transition
            if [ -e $out/bin/switch-to-configuration ]; then
              mv $out/bin/switch-to-configuration $out/bin/.nixlab-size-switch
              cat > $out/bin/switch-to-configuration <<EOF
            #!${pkgs.runtimeShell}
            # nixlab (modules/size): while k3s here still holds the cluster,
            # this system's last cluster step instead.
            case "\''${1-}" in
              switch | boot | test)
                if [ -d /var/lib/rancher/k3s/server ] && [ ! -e ${off} ]; then
                  ${pkgs.coreutils}/bin/mkdir -p ${dirOf finalFile}
                  echo $out > ${finalFile}
                  echo "nixlab: k3s here still holds the cluster: activating the lab's last cluster step to hand the apps back" >&2
                  exec $out/nixlab-size-transition/bin/switch-to-configuration "\$@"
                fi
                ;;
            esac
            exec $out/bin/.nixlab-size-switch "\$@"
            EOF
              chmod +x $out/bin/switch-to-configuration
            fi
          '';
          systemd.services.nixlab-size-select = {
            description = "nixlab: the lab's last cluster step while k3s here still holds the cluster";
            wantedBy = [ "multi-user.target" ];
            after = [ "local-fs.target" ];
            restartTriggers = [ cfg.transitionSystem ];
            path = [
              pkgs.coreutils
              config.systemd.package
            ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
            };
            script = ''
              [ -d /var/lib/rancher/k3s/server ] || exit 0
              [ ! -e ${off} ] || exit 0
              self=$(readlink -f /run/current-system)
              mkdir -p "$(dirname ${finalFile})"
              echo "$self" > ${finalFile}
              echo "k3s here still holds the cluster: switching to the lab's last cluster step (size-transition) to hand the apps back"
              systemd-run --unit="nixlab-size-transition-$(date +%s)" --collect --no-block "$self/nixlab-size-transition/bin/switch-to-configuration" ${cfg.switchAction}
            '';
          };
        })

        # While it shrinks: once Kubernetes is off here, k3s stays off.
        (mkIf (k3s && size.phase == "shrinking") {
          systemd.services.k3s.unitConfig.ConditionPathExists = "!${off}";
        })

        # Without Kubernetes: never while k3s here still holds an app's data.
        (mkIf (!settings.kubernetes.enable && size.movers != [ ] && size.transitionLab == null) {
          system.preSwitchChecks.nixlab-size = ''
            if ${config.systemd.package}/bin/systemctl is-active --quiet k3s.service && [ ! -e ${off} ]; then
              pending=""
              apps=(${lib.escapeShellArgs size.movers})
              for app in "''${apps[@]}"; do
                state=$(${pkgs.coreutils}/bin/cut -d' ' -f3 "/run/nixlab/handover/$app.takeover" 2>/dev/null || true)
                case "$state" in ok | restored) ;; *) pending="$pending $app" ;; esac
              done
              if [ -n "$pending" ]; then
                echo "nixlab: this machine still runs Kubernetes, with these apps' data on it:$pending. Turning it off now would leave that data behind. Shrinking a cluster to one machine: add kubernetes.retire = true to vars.nix (the lab then hands them back by itself first; nixlab shrink writes it), or set kubernetes.runsApps = false first and turn Kubernetes off once they run here (docs/adding-nodes.md)." >&2
                exit 1
              fi
            fi
          '';
        })
      ];
    };
}
