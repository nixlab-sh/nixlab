# The VPN behind one interface (modules/core/vpn): who the peers are, what
# each may reach, their client configs and the VPN-only sites are computed
# once, and each runtime provides the interface. Parity: a lab rendered on
# Kubernetes and the same lab natively have the same peers, the same
# per-peer rules (as data, and as the same iptables lines in the same
# chain), the same client configs and the same VPN-only sites.
{
  catalogKube,
  coreInputs,
  coreParity,
  expect,
  is,
  labs,
  lib,
  master,
  nativeApp,
  object,
  twins,
  variants,
}:

let
  coreVpn = import ../../modules/core/vpn { inherit lib; };
  coreDns = import ../../modules/core/dns { inherit lib; };
  # net (nixlab.net, at its real call sites): tests/ aren't scanned by
  # no-cross-imports, so this is the direct import.
  net = import ../../lib/network/net.nix { inherit lib; };
  vpnOf = lab: coreVpn.for (coreInputs lab // { inherit net; });
  dnsOf = lab: coreDns.for (coreInputs lab);
  # nixlab's own VPN-only pages (Longhorn's UI without single sign-on):
  # Kubernetes only.
  platformVpnHosts =
    lab:
    lib.concatMap (r: r.hosts) (lib.filter (r: r.platform && r.exposure == "vpn") (dnsOf lab).routes);
  ownSites = lab: v: lib.filter (s: !(lib.elem s.host (platformVpnHosts lab))) v.sites;

  # What each runtime renders.
  configMap = lab: (object lab "wireguard" "ConfigMap" "wireguard-config").data;
  setupScript =
    lab:
    lib.head
      (lib.head (object lab "wireguard" "Deployment" "wireguard").spec.template.spec.initContainers).args;
  nativeConf = lab: (master lab).sops.templates."nixlab-wg0.conf".content;
  # The script wg0's PostUp runs natively (its path cut out of the config,
  # which keeps its context, so it can be read).
  nativeUp =
    lab:
    let
      conf = nativeConf lab;
      parts = builtins.match "(.*PostUp = )([^\n]*)\n.*" conf;
    in
    builtins.readFile (
      builtins.substring (builtins.stringLength (lib.elemAt parts 0)) (builtins.stringLength (
        lib.elemAt parts 1
      )) conf
    );

  # The pairs: one lab natively and on Kubernetes (kubernetes.enable
  # flipped), with the VPN on and users in every kind of group: admin
  # (alice), family (bob, its LAN), friends (carol, nothing), a group of
  # its own (dave, one address), a disabled one (erin); and a VPN-only
  # native app for the family group only. Without Pi-hole, so VPN clients'
  # DNS is the same on both sides (upstreamDns)...
  device = ip: group: {
    inherit ip group;
    publicKeySecret = "${group}_wg_public_key";
    allowedIPs = "10.0.100.0/24";
    description = "test";
    enabled = true;
  };
  user = name: devices: {
    email = "${name}@example.org";
    displayName = name;
    vpn = devices;
  };
  vpnLab = lib.recursiveUpdate variants.no-kubernetes-multi {
    overrides = {
      dns.enable = false;
      vpn.groups.media.allowedNetworks = [ "192.168.1.20/32" ];
      users = {
        carol = user "carol" { carol = device "10.0.100.4" "friends"; };
        # dave's device, signing in as him.
        david = user "david" { dave = device "10.0.100.5" "media"; };
        erin = user "erin" {
          erin = device "10.0.100.6" "guests" // {
            enabled = false;
          };
        };
      };
    };
    extraAppModules = variants.no-kubernetes-multi.extraAppModules ++ [
      (
        { nixlab, ... }:
        nativeApp nixlab "vault" 8090 {
          exposure = "vpn";
          vpnGroups = [ "family" ];
        }
      )
    ];
  };
  usersPair = twins vpnLab;
  usersNative = usersPair.native;
  usersKube = usersPair.kube;
  # ...and the catalog's apps on one machine (Vaultwarden VPN-only), with
  # Pi-hole: VPN clients use it, at the address each runtime gives it.
  pairs = {
    users = usersPair // {
      sameDns = true;
    };
    catalog = {
      native = labs.catalog;
      kube = catalogKube;
      sameDns = false;
    };
  };

  # The rules and client configs with VPN clients' DNS server left out
  # (it's Pi-hole's address, which differs by runtime).
  withoutDns =
    fw:
    fw
    // {
      dns = null;
      restricted = map (
        p: p // { allowed = lib.filter (r: r.destination != fw.dns || r.port != 53) p.allowed; }
      ) fw.restricted;
    };
  sites = v: map (s: { inherit (s) host vpnGroups sources; }) v.sites;

  parity =
    name:
    {
      native,
      kube,
      sameDns,
    }:
    let
      n = vpnOf native;
      k = vpnOf kube;
    in
    [
      (is (
        n.name == coreVpn.implementations.native.name && k.name == coreVpn.implementations.kubernetes.name
      ) "${name}: natively and on Kubernetes, each its own implementation")
      (is (n.enable && k.enable) "${name}: the VPN runs on both sides")
      (is (n.users == k.users && n.peers == k.peers && n.peers != [ ])
        "${name}: the same users and peers (addresses, groups, keys' references, single sign-on identities)"
      )
      (is (withoutDns n.firewall == withoutDns k.firewall) "${name}: the same per-peer rules, as data")
      (is (
        n.dns == (dnsOf native).vpnDns && k.dns == (dnsOf kube).vpnDns
      ) "${name}: VPN clients' DNS server is the lab's DNS' (vpnDns), on each side")
      (is (
        lib.mapAttrs (_: c: removeAttrs c [ "dns" ]) n.clients
        == lib.mapAttrs (_: c: removeAttrs c [ "dns" ]) k.clients
      ) "${name}: the same client configs (address, AllowedIPs, endpoint)")
      (is
        (
          sites n == sites { sites = ownSites kube k; } && map (s: s.host) n.sites == (dnsOf native).vpnHosts
        )
        "${name}: the same VPN-only sites (but nixlab's own pages, Kubernetes only), who each lets in, the names the lab's DNS keeps VPN-only"
      )
      (is (
        lib.all (h: lib.elem h (map (s: s.host) k.sites)) (platformVpnHosts kube)
        && lib.sort lib.lessThan (map (s: s.host) k.sites) == (dnsOf kube).vpnHosts
      ) "${name}: on Kubernetes, nixlab's own VPN-only pages are VPN sites too, as its DNS says")
      # Each side renders the shared rules with the one function, the same
      # way: the same lines in the same chain.
      (is
        (
          n.rules == coreVpn.iptables n.firewall
          && k.rules == coreVpn.iptables k.firewall
          && n.chain == k.chain
        )
        "${name}: each side's rules are the shared rules, rendered by core/vpn's iptables, in the same chain"
      )
      (is (
        coreVpn.iptables (withoutDns n.firewall) == coreVpn.iptables (withoutDns k.firewall)
      ) "${name}: both sides render the same iptables lines (but the DNS server's address)")
      (is (
        lib.hasInfix (lib.concatMapStrings (r: r + "\n") n.rules) (nativeUp native)
        &&
          lib.hasInfix (lib.concatMapStrings (r: "PostUp = ${r}\n") k.rules)
            (configMap kube)."wg0.conf.template"
      ) "${name}: wg0's PostUp (natively) and the pod's wg0.conf (Kubernetes) run those rules")
      (is (
        lib.hasInfix "iptables -I FORWARD 1 -i wg0 -j ${n.chain}" (nativeUp native)
        && lib.hasInfix "iptables -I FORWARD 1 -i wg0 -j ${k.chain}" (configMap kube)."wg0.conf.template"
      ) "${name}: on both sides FORWARD jumps to the chain first, for everything in from wg0")
      (is (
        lib.all (p: lib.hasInfix "AllowedIPs = ${p.allowedIPs}\n" (nativeConf native)) n.peers
        && lib.all (
          p:
          lib.hasInfix "peer ${
            lib.escapeShellArgs [
              p.name
              p.key.key
              (lib.removeSuffix "/32" p.allowedIPs)
            ]
          }" (setupScript kube)
        ) k.peers
      ) "${name}: natively wg0's template, on Kubernetes the init container, add every peer")
      (is (lib.all (
        p: (master native).sops.secrets."nixlab-wg-peer-${p.name}".key == "stringData/${p.key.key}"
      ) n.peers) "${name}: natively each peer's key is the same key of wireguard-secrets")
      (is (lib.all (c: (configMap kube).${c} == coreVpn.clientConfig k.clients.${c}) (
        lib.attrNames k.clients
      )) "${name}: the pod's client configs are the shared ones")
    ]
    ++ lib.optionals sameDns [
      (is (
        n.firewall == k.firewall && n.clients == k.clients
      ) "${name}: with the same DNS server, rules and client configs are entirely the same")
      (is (n.rules == k.rules) "${name}: and so are their iptables lines, line for line")
    ];

  users = vpnOf usersNative;
  bob = lib.findFirst (u: u.name == "bob") null users.users;
  # the VPN's lower-level modules reach the lab only through the top-level
  # evaluation (step F, after DNS's pilot): its settings (options.nix), the native WireGuard module (wireguard/) and the VPN's pod (modules/k8s/platform/vpn, which applies its own pieces and Dex's kubernetes.nix itself) are
  # nixlab.modules.{vars,nixos,nixidy}.vpn there, and none of the
  # files that used to import them (modules/nixos/base/node.nix,
  # modules/k8s/nixidy.nix, modules/vars/options.nix) does any more - so
  # removing them from the top-level evaluation would remove them
  # everywhere, not leave a second way in.
  top = (import ../../modules/core { inherit lib; }).top.config.nixlab;
  underVpn =
    p:
    builtins.isPath p
    && (
      lib.hasPrefix (toString ../../modules/core/vpn) (toString p)
      || lib.hasPrefix (toString ../../modules/k8s/platform/vpn) (toString p)
    );
  nodeImports =
    (import ../../modules/nixos/base/node.nix {
      inherit lib;
      config = { };
    }).imports;
  nixidyImports =
    (import ../../modules/k8s/nixidy.nix
      {
        vars = null;
        appsDir = null;
        nixlab = {
          modulesIn = import ../../lib/helpers/modules-in.nix { inherit lib; };
          core = import ../../modules/core { inherit lib; };
          unfinished = [ ];
          catalogApps.modules = [ ];
        };
      }
      {
        inherit lib;
        config = { };
      }
    ).imports;
  topLevelChecks = [
    (is
      (
        coreVpn.topLevelModules == [
          ../../modules/core/vpn/options.nix
          ../../modules/core/vpn/wireguard
          ../../modules/k8s/platform/vpn
        ]
      )
      "modules/core/vpn/default.nix's topLevelModules is exactly core/vpn/options.nix, core/vpn/wireguard, k8s/platform/vpn"
    )
  ]
  ++
    map
      (
        class:
        is (
          top.modules.${class} ? vpn
        ) "the top-level evaluation has the VPN's ${class} modules (nixlab.modules.${class}.vpn)"
      )
      [
        "vars"
        "nixos"
        "nixidy"
      ]
  ++ [
    (is (!lib.any underVpn nodeImports)
      "modules/nixos/base/node.nix imports none of the VPN's files (its NixOS modules come only through the top-level evaluation)"
    )
    (is (!lib.any underVpn nixidyImports)
      "modules/k8s/nixidy.nix imports none of the VPN's files (its nixidy modules come only through the top-level evaluation)"
    )
    (is (
      !lib.hasInfix "core/vpn" (builtins.readFile ../../modules/nixos/base/node.nix)
      && !lib.hasInfix "platform/vpn" (builtins.readFile ../../modules/k8s/nixidy.nix)
      && !lib.hasInfix "../core/vpn/options.nix" (builtins.readFile ../../modules/vars/options.nix)
    ) "node.nix, nixidy.nix and modules/vars/options.nix don't name the VPN's files")
  ];

in
{
  core-vpn = expect "core-vpn" (
    coreParity {
      core = coreVpn;
      what = "VPN";
      dir = "vpn";
      of = vpnOf;
      kube = labs.default;
      native = usersNative;
    }
    ++ [

      # The shared values.
      (is (
        map (u: u.name) users.users == [
          "alice"
          "bob"
          "carol"
          "dave"
        ]
      ) "the enabled users, by name (erin is disabled)")
      (is
        (
          bob == {
            name = "bob";
            address = "10.0.100.3";
            group = "family";
            admin = false;
            networks = [ "192.168.1.0/24" ];
            key = {
              secret = "wireguard-secrets";
              key = "bob_wg_public_key";
            };
            allowedIPs = "10.0.100.0/24";
            ssoUser = "bob";
            email = "bob@example.org";
          }
        )
        "a device: address, group and its networks, its key's reference, its single sign-on identity (its user's name) and its user's email"
      )
      (is (
        (lib.findFirst (u: u.name == "dave") null users.users).ssoUser == "david"
      ) "single sign-on identity: the device's user (david's device dave)")
      (is
        (
          users.firewall.admins == [
            {
              name = "alice";
              address = "10.0.100.2";
            }
          ]
          &&
            map (p: p.name) users.firewall.restricted == [
              "bob"
              "carol"
              "dave"
            ]
          &&
            (lib.findFirst (p: p.name == "carol") null users.firewall.restricted).allowed == [
              {
                destination = "192.168.1.1";
                protocol = "udp";
                port = 53;
              }
              {
                destination = "192.168.1.1";
                protocol = "tcp";
                port = 53;
              }
            ]
        )
        "the rules: admins unrestricted; every other peer DNS (both protocols), then its group's networks (friends: none)"
      )
      (is (
        users.rules == [
          "iptables -A NIXLAB-WG-PEERS -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.2/32 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.3/32 -d 192.168.1.1 -p udp --dport 53 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.3/32 -d 192.168.1.1 -p tcp --dport 53 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.3/32 -d 192.168.1.0/24 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.4/32 -d 192.168.1.1 -p udp --dport 53 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.4/32 -d 192.168.1.1 -p tcp --dport 53 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.5/32 -d 192.168.1.1 -p udp --dport 53 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.5/32 -d 192.168.1.1 -p tcp --dport 53 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -s 10.0.100.5/32 -d 192.168.1.20/32 -j ACCEPT"
          "iptables -A NIXLAB-WG-PEERS -j DROP"
        ]
      ) "the chain decides: replies, admins, each peer's DNS and networks accepted; the rest dropped")
      (is (
        (vpnOf usersKube).rules == users.rules
      ) "on Kubernetes the same lines, in the same chain (the pod's FORWARD, natively the node's)")
      (is
        (
          users.clients.bob == {
            privateKey = "__PASTE_BOB_PRIVATE_KEY_HERE__";
            address = "10.0.100.3/32";
            dns = "192.168.1.1";
            serverKey = "__SERVER_PUBLIC_KEY__";
            endpoint = "__WG_SERVER_ENDPOINT__:51820";
            allowedIPs = "10.0.100.0/24";
          }
        )
        "a client config: its address, the VPN's DNS server, its AllowedIPs; keys and endpoint as the server's placeholders"
      )
      (is
        (
          sites users == [
            {
              host = "vault.yourdomain.example.com";
              vpnGroups = [ "family" ];
              sources = [ "10.0.100.3" ];
            }
          ]
          && (lib.head users.sites).upstream == "127.0.0.1:8090"
          &&
            (lib.head (ownSites usersKube (vpnOf usersKube))).upstream == net.serviceUrl {
              name = "vault";
              namespace = "vault";
              port = 80;
            }
        )
        "a VPN-only site: its host, who it lets in (the family group's bob), where each runtime proxies to"
      )
      (is (
        !users.sso.enable && !(vpnOf usersKube).sso.enable && (vpnOf labs.sso).sso.enable
      ) "single sign-on: only on Kubernetes, with sso.enable")

      # Who consumes them.
      (is (lib.all (
        u:
        lib.hasInfix "remote_ip ${u.address}" (configMap labs.sso).Caddyfile
        && lib.hasInfix ''header_up X-Remote-User "${u.ssoUser}"'' (configMap labs.sso).Caddyfile
      ) (vpnOf labs.sso).users) "the VPN pod's Caddy vouches for each user's identity at their address")
      (is (
        lib.all (
          s:
          lib.hasInfix "@vpn_users remote_ip ${lib.concatStringsSep " " s.sources}" (configMap labs.exposure)
          .Caddyfile
        ) (vpnOf labs.exposure).sites
        && map (s: s.host) (vpnOf labs.exposure).sites != [ ]
      ) "the VPN pod's Caddy serves every VPN-only site to those it lets in")
      (is (lib.hasInfix "@outside not remote_ip 10.0.100.3\n"
        (master usersNative).services.caddy.virtualHosts."vault.yourdomain.example.com".extraConfig
      ) "natively, the gateway's Caddy lets in whom the site does")
      (is ((vpnOf labs.local-storage).sites == [ ] && !((configMap labs.local-storage) ? Caddyfile))
        "no VPN-only site and no single sign-on: no Caddy (the lab without Longhorn, whose UI is VPN-only)"
      )
      (is
        (
          map (s: s.host) (vpnOf labs.default).sites == [ "longhorn.yourdomain.example.com" ]
          && (lib.head (vpnOf labs.default).sites).sources == [ "10.0.100.2" ]
          && (configMap labs.default) ? Caddyfile
        )
        "Longhorn's UI without single sign-on: a VPN-only site for the admin group (alice), so the VPN's Caddy runs"
      )
    ]
    ++ lib.concatLists (lib.mapAttrsToList parity pairs)
    ++ topLevelChecks
  );
}
