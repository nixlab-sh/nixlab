# NixOS VM test of external routes (vars.nix routes) on Kubernetes: a plain
# HTTP server on a machine outside the lab ("dockerbox", the old Docker
# box), served by the gateway (Traefik, cert-manager with the internal CA,
# MetalLB) at https://<name>.<domain> through a Service without a selector
# and an EndpointSlice at the old box's address, once as a lan route and
# once as a public one, with lan.subnet narrowed so that dockerbox itself
# is outside it. Machines are numbered by name: dockerbox .1, tmaster .2.
# Checks that:
# - both routes get their listener's certificate and answer from the
#   master over HTTPS with the old box's page, under a certificate the
#   lab's CA vouches for; no pods: the backend is the old box
# - from outside lan.subnet, the public route answers and the lan one is
#   refused (403), never reaching the old box
{
  allPodsReady,
  pkgs,
  images,
  k,
  mkVmLab,
  mkVmTest,
  vmNode,
  allLayersOff,
}:

let
  inherit (pkgs) lib;
  domain = "yourdomain.example.com";
  oldBox = {
    address = "192.168.1.1";
    port = 8000;
  };
  lab = mkVmLab {
    overrides = allLayersOff // {
      metallb.enable = true;
      ingress.enable = true;
      certManager.enable = true;
      nodes.tmaster.address = "192.168.1.2";
      # The LAN is the master's half of a /31 (.2 and .3): dockerbox (.1)
      # isn't in it.
      lan.subnet = "192.168.1.2/31";
      routes = {
        oldbox = oldBox;
        shared = oldBox // {
          exposure = "public";
        };
      };
    };
  };
  ip = "192.168.1.193"; # gateway.address: the gateway (MetalLB)
  page = "served by the old box";
  host = name: "${name}.${domain}";
  url = name: "--resolve ${host name}:443:${ip} https://${host name}/";
  listener = name: "https-${lib.replaceStrings [ "." ] [ "-" ] (host name)}";
  verified =
    name: "curl -sS --max-time 10 --cacert /tmp/ca.crt ${url name} | grep -c '${page}' >/dev/null";
  status = name: "curl -sk -o /dev/null -w '%{http_code}' --max-time 10 ${url name}";
in
mkVmTest {
  name = "nixlab-routes";
  inherit lab;

  node = {
    imports = [
      (vmNode lab "tmaster" {
        memory = 4096;
        cores = 4;
        diskSize = 8192;
        persist = 12288;
        # The same platform as vm-native-app's (tests/vm/preloads.nix usedBy).
        images = builtins.attrValues images.vm-native-app;
      })
    ];
    # MetalLB's speaker answers ARP for gateway.address and talks to its peers.
    networking.firewall.allowedTCPPorts = [ 7946 ];
    networking.firewall.allowedUDPPorts = [ 7946 ];
    modules.k8s.stripImageDigests = true;
    environment.systemPackages = [ pkgs.curl ];
  };

  # The old box: a plain HTTP server, nothing of nixlab's.
  extraNodes.dockerbox = {
    environment.systemPackages = [ pkgs.curl ];
    systemd.services.old-app = {
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      script = ''
        mkdir -p /run/old-app
        echo '${page}' > /run/old-app/index.html
        cd /run/old-app
        exec ${pkgs.python3}/bin/python3 -m http.server ${toString oldBox.port}
      '';
    };
    networking.firewall.allowedTCPPorts = [ oldBox.port ];
  };

  subtests = [
    {
      name = "the old box, the gateway and the routes' certificates come up";
      steps = [
        {
          on = "dockerbox";
          waitForUnit = "old-app.service";
          timeout = 300;
        }
        { waitForUnit = "k3s.service"; }
        {
          waitUntil = "${k} get nodes | grep -w Ready";
          timeout = 900;
        }
        {
          waitUntil = "${k} -n gateway-system rollout status deploy/traefik --timeout=10s";
          timeout = 600;
        }
        {
          waitUntil = "${k} -n gateway-system wait --for=condition=Ready certificate/${listener "oldbox"} certificate/${listener "shared"} --timeout=10s";
          timeout = 900;
        }
        {
          waitUntil = "${k} -n gateway-system get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}' | grep -x ${ip}";
          timeout = 300;
        }
        {
          succeed = "${k} -n gateway-system get secret ${listener "oldbox"} -o jsonpath='{.data.ca\\.crt}' | base64 -d > /tmp/ca.crt";
        }
      ];
    }
    (allPodsReady { })
    {
      name = "from the master (inside lan.subnet): both routes answer over HTTPS";
      steps = [
        {
          desc = "the lan route, with a certificate the lab's CA vouches for";
          waitUntil = verified "oldbox";
          timeout = 300;
        }
        {
          desc = "the public route";
          waitUntil = verified "shared";
          timeout = 120;
        }
        {
          desc = "no pods: the route's backend is the old box";
          succeed = "[ -z \"$(${k} -n oldbox get pods -o name)\" ] && ${k} -n oldbox get endpointslice oldbox-external -o jsonpath='{.endpoints[0].addresses[0]}' | grep -x ${oldBox.address}";
        }
      ];
    }
    {
      name = "from outside lan.subnet: the public route answers, the lan one refuses";
      steps = [
        {
          on = "dockerbox";
          desc = "the public route answers";
          waitUntil = "[ \"$(${status "shared"})\" = 200 ]";
          timeout = 120;
        }
        {
          on = "dockerbox";
          desc = "the lan route answers 403";
          succeed = "[ \"$(${status "oldbox"})\" = 403 ]";
        }
        {
          on = "dockerbox";
          desc = "and never reaches the old box";
          fail = "curl -sk --max-time 10 ${url "oldbox"} | grep -c '${page}'";
        }
      ];
    }
  ];

  onFailure = [
    "${k} get gateway,httproute,svc,endpointslice -A 2>&1 | tail -40; ${k} -n gateway-system logs deploy/traefik --tail=30 2>&1"
    {
      on = "dockerbox";
      cmd = "systemctl status old-app --no-pager | tail -10; curl -skv --max-time 10 ${url "oldbox"} 2>&1 | tail -15";
    }
  ];
}
