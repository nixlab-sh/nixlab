# NixOS VM test of external routes (vars.nix routes) without Kubernetes:
# a plain HTTP server on a machine outside the lab ("dockerbox", the old
# Docker box), served by the master's Caddy at https://<name>.<domain>,
# once as a lan route and once as a public one, with lan.subnet narrowed so
# that dockerbox itself is outside it (as in exposure.nix). Machines are
# numbered by name: dockerbox .1, tmaster .2. Dockerbox also answers HTTPS,
# behind nginx in front of the same plain server, with a certificate from a
# small test CA (generated here, never checked in: a build of this test
# never needs its private key again) that the master trusts. Checks that:
# - from the master (inside lan.subnet), both plain-HTTP routes answer over
#   HTTPS with the old box's page, under a certificate the lab's CA vouches
#   for
# - scheme = "https" (routes.nix, native.nix, caddy/default.nix proxyTo) is
#   native end to end: a route to the trusted upstream, naming it with
#   tlsServerName, gets its page; one whose tlsServerName doesn't match its
#   certificate is refused (502: the gateway never trusts it); and
#   insecureSkipVerify = true gets a self-signed upstream's page anyway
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
  # The upstream's own HTTPS, in front of the same page (nginx, as
  # tests/vm/tailscale.nix's headscale): the name a trusted route's
  # tlsServerName gives it, and the one a mismatched route gives it
  # instead (not on the certificate, so the gateway refuses it).
  trustedName = "trusted.home.arpa";
  mismatchName = "wrong.home.arpa";
  trustedPort = 8443;
  selfSignedPort = 8444;
  # The CA the master trusts (security.pki.certificateFiles below), a
  # certificate it signs for trustedName, and a certificate it never signed
  # (self-signed, for insecureSkipVerify) - a short-lived test CA generated
  # at build time, not a checked-in key (tests/vm/tailscale.nix uses a fixed
  # fixture instead, for a certificate shared and compared across builds;
  # this one is built and used once, within a single test build, so a fresh
  # one each time costs nothing).
  certs = pkgs.runCommand "routes-https-test-certs" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir -p $out

    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
      -keyout ca.key -out $out/ca.crt -days 1 -subj /CN=nixlab-test-ca 2>/dev/null

    # Go's TLS client (Caddy) needs a SAN: a bare CN isn't enough.
    openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
      -keyout $out/leaf.key -out leaf.csr -subj /CN=${trustedName} 2>/dev/null
    openssl x509 -req -in leaf.csr -CA $out/ca.crt -CAkey ca.key -CAcreateserial \
      -out $out/leaf.crt -days 1 -extfile <(echo "subjectAltName=DNS:${trustedName}") 2>/dev/null

    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
      -keyout $out/self.key -out $out/self.crt -days 1 -subj /CN=nixlab-test-selfsigned 2>/dev/null
  '';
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
        trusted = oldBox // {
          port = trustedPort;
          scheme = "https";
          tlsServerName = trustedName;
        };
        mismatch = oldBox // {
          port = trustedPort;
          scheme = "https";
          tlsServerName = mismatchName;
        };
        selfsigned = oldBox // {
          port = selfSignedPort;
          scheme = "https";
          insecureSkipVerify = true;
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
    # The test CA (above): what the "trusted" and "mismatch" routes'
    # upstream certificate is checked against.
    security.pki.certificateFiles = [ "${certs}/ca.crt" ];
  };
  # The old box: a plain HTTP server, nothing of nixlab's, plus two HTTPS
  # fronts for it (nginx) - one with a certificate the master trusts, one
  # self-signed, never vouched for by that CA.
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
    services.nginx = {
      enable = true;
      virtualHosts = {
        nixlab-test-trusted = {
          onlySSL = true;
          listen = [
            {
              addr = "0.0.0.0";
              port = trustedPort;
              ssl = true;
            }
          ];
          sslCertificate = "${certs}/leaf.crt";
          sslCertificateKey = "${certs}/leaf.key";
          locations."/".proxyPass = "http://127.0.0.1:${toString oldBox.port}";
        };
        nixlab-test-selfsigned = {
          onlySSL = true;
          listen = [
            {
              addr = "0.0.0.0";
              port = selfSignedPort;
              ssl = true;
            }
          ];
          sslCertificate = "${certs}/self.crt";
          sslCertificateKey = "${certs}/self.key";
          locations."/".proxyPass = "http://127.0.0.1:${toString oldBox.port}";
        };
      };
    };
    networking.firewall.allowedTCPPorts = [
      oldBox.port
      trustedPort
      selfSignedPort
    ];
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
          on = "dockerbox";
          waitForUnit = "nginx.service";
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
      name = "scheme = \"https\": served natively, end to end";
      steps = [
        {
          desc = "the trusted upstream (tlsServerName naming its certificate) answers with its page";
          waitUntil = verified "trusted";
          timeout = 120;
        }
        {
          desc = "a tlsServerName that doesn't match the upstream's certificate: the gateway refuses it (502), never the old box's page";
          waitUntil = "[ \"$(${status "mismatch"})\" = 502 ]";
          timeout = 120;
        }
        {
          desc = "insecureSkipVerify = true: a self-signed upstream still answers";
          waitUntil = verified "selfsigned";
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
      cmd = "systemctl status old-app nginx --no-pager | tail -20; curl -skv --max-time 10 ${url "oldbox"} 2>&1 | tail -15";
    }
  ];
}
