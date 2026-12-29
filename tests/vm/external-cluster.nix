# nixlab's apps on a Kubernetes cluster that's yours (kubernetes.external):
# a plain k3s (nixpkgs' services.k3s, none of nixlab's node modules, its own
# Traefik off), "your" gateway on it (nixlab's Traefik render of
# external-gateway-vm, applied like any manifests: a Gateway API controller
# with its Gateway nixlab in gateway-system), then nixlab's render of one
# app (external-cluster-vm) applied with kubectl, as your GitOps controller
# would: it runs, its volume binds on your storage class (k3s' local-path),
# its route attaches to your gateway and it answers through it, with its
# NetworkPolicy letting your gateway in (k3s enforces them). Argo CD or
# Flux themselves aren't in this test: what they sync is the render, which
# the unit tests check (tests/unit/external-cluster.nix).
{
  images,
  k,
  labs,
  pkgs,
  mkVmTest,
}:

let
  lab = labs.external-cluster-vm;
  gateway = labs.external-gateway-vm;
  apply = import ./apply-render.nix { inherit pkgs; };
  applyDir = dir: "KUBECONFIG=/etc/rancher/k3s/k3s.yaml ${apply}/bin/apply-render ${dir} yes";
  # "Your" gateway, its images by tag: k3s' own image import (nixpkgs'
  # services.k3s.images, none of nixlab's node setup) knows the preloaded
  # images by their tags only, and this cluster has no registry to resolve
  # a digest from. (Only the gateway's: nixlab's render of the app is
  # applied as it is.)
  yourGateway = pkgs.runCommand "your-gateway" { } ''
    cp -rL ${gateway.nixidyEnv.environmentPackage}/traefik $out
    chmod -R u+w $out
    find $out -name '*.yaml' -exec sed -i -E 's/@sha256:[0-9a-f]{64}//g' {} +
  '';
  host = "whoami.${lab.vars.domain}";
in
mkVmTest {
  name = "nixlab-external-cluster";

  node = {
    services.k3s = {
      enable = true;
      role = "server";
      extraFlags = "--disable=traefik";
      images = [ pkgs.k3s.passthru.airgap-images ] ++ builtins.attrValues images.vm-external-cluster;
    };
    virtualisation = {
      memorySize = 3072;
      cores = 2;
      diskSize = 8192;
    };
    networking.firewall.enable = false;
    environment.systemPackages = [ pkgs.curl ];
  };

  subtests = [
    {
      name = "a plain k3s";
      steps = [
        { waitForUnit = "k3s.service"; }
        { waitUntil = "${k} get nodes | grep -w Ready"; }
      ];
    }
    {
      name = "your gateway: a Gateway API controller and its Gateway";
      steps = [
        {
          succeed = applyDir yourGateway;
          timeout = 600;
        }
        {
          waitUntil = "${k} -n gateway-system rollout status deploy/traefik --timeout=10s";
          timeout = 600;
        }
        {
          waitUntil = "${k} -n gateway-system wait --for=condition=Programmed gateway/nixlab --timeout=10s";
          timeout = 300;
        }
      ];
    }
    {
      name = "nixlab's render of the app, applied as your GitOps controller would";
      steps = [
        {
          succeed = applyDir "${lab.nixidyEnv.environmentPackage}/whoami";
          timeout = 600;
        }
        {
          waitUntil = "${k} -n whoami rollout status deploy/whoami --timeout=10s";
          timeout = 600;
        }
        {
          desc = "its volume, on your storage class, bound";
          waitUntil = "[ \"$(${k} -n whoami get pvc -o jsonpath='{.items[*].spec.storageClassName} {.items[*].status.phase}')\" = 'local-path Bound' ]";
          timeout = 120;
        }
        {
          desc = "its route, accepted by your gateway";
          waitUntil = "${k} -n whoami get httproute whoami -o jsonpath='{.status.parents[0].conditions[?(@.type==\"Accepted\")].status}' | grep -x True";
          timeout = 120;
        }
        {
          desc = "it answers through your gateway (its NetworkPolicy lets the gateway in)";
          waitUntil = "curl -sf -H 'Host: ${host}' http://$(${k} -n gateway-system get svc -l app.kubernetes.io/name=traefik -o jsonpath='{.items[0].spec.clusterIP}')/ | grep -c 'Hostname: whoami' >/dev/null";
          timeout = 180;
        }
        {
          desc = "nothing of nixlab's core on your cluster";
          succeed = ''
            for ns in argocd flux-system longhorn-system metallb-system cert-manager dns-system wireguard-system monitoring; do
              if out=$(${k} get namespace $ns 2>&1); then echo "$ns exists"; exit 1; fi
              grep -c NotFound <<<"$out" >/dev/null || exit 1
            done
          '';
        }
      ];
    }
  ];

  onFailure = [
    "${k} get pods,svc,pvc -A -o wide"
    "${k} get gateway,httproute -A -o yaml"
    "${k} -n gateway-system logs deploy/traefik --tail=50"
  ];
}
