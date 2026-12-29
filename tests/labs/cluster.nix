# Node topology: high availability, the master+worker pair, and the
# one-machine profile.
{
  mkNode,
  soloMaster,
  gatewayVmApp,
  allLayersOff,
  whoamiApp,
}:

let
  # The master alone, at a fixed address (replace.nodes.tmaster).
  # One machine with the whole platform (profile = "single").
  singleNode = {
    overrides.profile = "single";
    replace.nodes.tmaster = soloMaster "192.168.1.50";
  };

  # Node names differ from hostnames, as in the template's example
  # (nodes.master.hostname = "mymaster").
  renamedNodes = {
    replace.nodes = {
      master = mkNode "mymaster" true {
        address = "192.168.1.10";
        encrypt = true;
      };
      worker1 = mkNode "worker1" false { address = "192.168.1.11"; };
    };
  };

  # Three masters with fixed addresses (the VM test network numbers machines
  # in name order: tmaster .1, tmaster2 .2, tmaster3 .3), and just k3s.
  haNode = name: n: mkNode name true { address = "192.168.1.${toString n}"; };
  haOverrides = allLayersOff // {
    nodes = {
      tmaster = haNode "tmaster" 1;
      tmaster2 = haNode "tmaster2" 2;
      tmaster3 = haNode "tmaster3" 3;
    };
  };

  # The master + worker VM test: real networking between two machines (the
  # test network numbers them in name order: tmaster .1, tworker .2), the
  # cluster's ports limited to the LAN.
  multinodeOverrides = allLayersOff // {
    nodes = {
      tmaster.address = "192.168.1.1";
      tworker.address = "192.168.1.2";
    };
    lan = {
      subnet = "192.168.1.0/24";
      restrictClusterPorts = true;
    };
  };

  # The single-node VM test: the platform on one machine (its address: the
  # test network numbers machines in name order, client .1, tmaster .2), with
  # a web app; no internet, so the internal CA.
  singleVm = {
    overrides = {
      profile = "single";
      cloudflare.enable = false;
    };
    replace.nodes.tmaster = soloMaster "192.168.1.2";
    extraAppModules = [ gatewayVmApp ];
  };

  # nixlab's apps on a Kubernetes cluster that's yours
  # (kubernetes.external): no nodes, and nixlab's own layers the template
  # turns on turned off; your gateways (one per routed level, the public
  # one's pods elsewhere), storage class and namespace labels. Two apps:
  # a lan one with a volume, a public one.
  externalCluster = {
    overrides = {
      kubernetes.external = {
        enable = true;
        gitops = "flux";
        gateways = {
          lan = {
            name = "internal";
            namespace = "gateways";
          };
          public = {
            name = "public";
            namespace = "gateways";
            sectionName = "https";
            podNamespace = "envoy-gateway-system";
          };
        };
        storageClass = "fast-ssd";
        namespaceLabels."example.org/team" = "homelab";
      };
      ingress.enable = false;
      certManager.enable = false;
      dns.enable = false;
      vpn.enable = false;
      cloudflare.enable = false;
    };
    replace.nodes = { };
    extraAppModules = [
      (
        { nixlab, ... }:
        {
          imports = [
            (whoamiApp nixlab "whoami" { storage."/data" = "1Gi"; })
            (whoamiApp nixlab "site" { exposure = "public"; })
          ];
        }
      )
    ];
  };
  # The VM test's (tests/vm/external-cluster.nix): a plain k3s, its
  # local-path storage, and as "your" gateway nixlab's Traefik from
  # externalGatewayVm (its Gateway nixlab, listener http, in
  # gateway-system), applied with kubectl.
  externalClusterVm = {
    overrides = {
      kubernetes.external = {
        enable = true;
        gateways.lan = {
          name = "nixlab";
          namespace = "gateway-system";
          sectionName = "http";
        };
        storageClass = "local-path";
      };
      ingress.enable = false;
      certManager.enable = false;
      dns.enable = false;
      vpn.enable = false;
      cloudflare.enable = false;
    };
    replace.nodes = { };
    extraAppModules = [
      ({ nixlab, ... }: whoamiApp nixlab "whoami" { storage."/data" = "16Mi"; })
    ];
  };
  # Its gateway: Traefik alone, plain HTTP, at the VM's address (the test
  # network's first machine).
  externalGatewayVm = {
    overrides = allLayersOff // {
      profile = "single";
      ingress.enable = true;
    };
    replace.nodes.tmaster = soloMaster "192.168.1.1";
  };

  variants = {
    external-cluster = externalCluster;
    external-cluster-vm = externalClusterVm;
    external-gateway-vm = externalGatewayVm;
    # Three masters (high availability), fixed addresses.
    ha = {
      overrides = haOverrides;
    };
    multinode-vm.overrides = multinodeOverrides;
    # Everything on one machine (profile = "single").
    single = singleNode;
    single-vm = singleVm;
    # The same with Blocky as the lab's DNS (tests/vm/dns-blocky.nix).
    single-blocky-vm = singleVm // {
      overrides = singleVm.overrides // {
        dns.provider = "blocky";
      };
    };
    # The same with AdGuard Home as the lab's DNS (tests/vm/dns-adguard.nix).
    single-adguard-vm = singleVm // {
      overrides = singleVm.overrides // {
        dns.provider = "adguard";
      };
    };
    # The same with Technitium DNS Server as the lab's DNS
    # (tests/vm/dns-technitium.nix).
    single-technitium-vm = singleVm // {
      overrides = singleVm.overrides // {
        dns.provider = "technitium";
      };
    };
  };
in
{
  inherit
    singleNode
    renamedNodes
    haNode
    haOverrides
    multinodeOverrides
    singleVm
    variants
    ;
}
