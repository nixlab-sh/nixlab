# NixOS VM test of external routes (vars.nix routes) without Kubernetes:
# a plain HTTP server on a machine outside the lab ("dockerbox", the old
# Docker box), served by the master's Caddy at https://<name>.<domain>,
# once as a lan route and once as a public one, with lan.subnet narrowed so
# that dockerbox itself is outside it (as in exposure.nix). Machines are
# numbered by name: dockerbox .1, tmaster .2. Checks that:
# - from the master (inside lan.subnet), both routes answer over HTTPS with
#   the old box's page, under a certificate the lab's CA vouches for
# - from outside lan.subnet, the public route answers and the lan one is
#   refused (403), never reaching the old box
{
  pkgs,
  mkVmLab,
  mkVmTest,
  vmNode,
  nativeSingle,
  soloMaster,
}:

let
  domain = "yourdomain.example.com";
  oldBox = {
    address = "192.168.1.1";
    port = 8000;
  };
  lab = mkVmLab {
    overrides = nativeSingle // {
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
    replace.nodes.tmaster = soloMaster "192.168.1.2";
  };
  page = "served by the old box";
  url = name: "--resolve ${name}.${domain}:443:192.168.1.2 https://${name}.${domain}/";
  caddyCa = "/var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt";
  # Through the gateway, checked against Caddy's own CA.
  verified =
    name: "curl -sS --max-time 10 --cacert ${caddyCa} ${url name} | grep -c '${page}' >/dev/null";
  status = name: "curl -sk -o /dev/null -w '%{http_code}' --max-time 10 ${url name}";
in
mkVmTest {
  name = "nixlab-routes-native";
  inherit lab;
  node = {
    imports = [
      (vmNode lab "tmaster" {
        cores = 2;
        persist = 1024;
      })
    ];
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
      name = "the old box and the gateway come up";
      steps = [
        {
          on = "dockerbox";
          waitForUnit = "old-app.service";
          timeout = 300;
        }
        {
          on = "dockerbox";
          waitUntil = "curl -sS --max-time 5 http://127.0.0.1:${toString oldBox.port}/ | grep -c '${page}' >/dev/null";
          timeout = 120;
        }
        {
          waitForUnit = "multi-user.target";
          timeout = 600;
        }
        {
          waitForUnit = "caddy.service";
          timeout = 300;
        }
      ];
    }
    {
      name = "from the master (inside lan.subnet): both routes answer over HTTPS";
      steps = [
        {
          desc = "the lan route, with a certificate Caddy's CA vouches for";
          waitUntil = verified "oldbox";
          timeout = 180;
        }
        {
          desc = "the public route";
          waitUntil = verified "shared";
          timeout = 60;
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
    "systemctl status caddy --no-pager | tail -20; journalctl -u caddy --no-pager | tail -30; cat /etc/caddy/caddy_config 2>/dev/null | head -60"
    {
      on = "dockerbox";
      cmd = "systemctl status old-app --no-pager | tail -10; curl -skv --max-time 10 ${url "oldbox"} 2>&1 | tail -15";
    }
  ];
}
