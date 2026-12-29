# nixlab's apps on a Kubernetes cluster that's yours (kubernetes.external,
# modules/k8s/external): the render has the apps and nothing of nixlab's
# core, their routes on your gateways, their volumes on your storage
# class, your namespace labels, no machines; whatever needs a capability
# only nixlab's own cluster has is refused, naming it (one case per such
# capability); the machines' tools refuse; the docs' table names every
# capability.
{
  expect,
  is,
  labs,
  lib,
  mkTestLab,
  mkTools,
  pkgs,
  refused,
  renders,
  testLabArgs,
  testLib,
  variants,
}:

let
  inherit (import ../../modules/k8s/external { inherit lib; }) capabilities;
  base = variants.external-cluster;
  lab = labs.external-cluster;
  env = lab.nixidyEnv.config;
  d = lab.vars._nixlab.derived;
  appNames = lib.subtractLists [ "apps" "__bootstrap" ] (lib.attrNames env.applications);
  objects = lib.concatMap (a: a.objects) (lib.attrValues env.applications);
  ofKind = kind: lib.filter (o: o.kind == kind) objects;
  route = name: lib.findFirst (o: o.kind == "HTTPRoute" && o.metadata.name == name) null objects;
  # The namespaces an app's NetworkPolicies let in.
  allowedInto =
    ns:
    lib.concatMap (
      p:
      lib.concatMap (
        rule:
        lib.concatMap (
          f:
          lib.optional (f ? namespaceSelector) f.namespaceSelector.matchLabels."kubernetes.io/metadata.name"
        ) (rule.from or [ ])
      ) (p.spec.ingress or [ ])
    ) (lib.filter (p: p.metadata.namespace == ns) (ofKind "NetworkPolicy"));

  # The lab with changes, and its vars.nix mistakes.
  with' = changes: lib.recursiveUpdate base changes;
  errorsOf = changes: (mkTestLab (with' changes)).errors;
  refusedFor = changes: text: lib.any (lib.hasInfix text) (errorsOf changes);
  # Without your lan gateway (only the public one).
  noLanArgs = base // {
    overrides = base.overrides // {
      kubernetes.external = base.overrides.kubernetes.external // {
        gateways = { inherit (base.overrides.kubernetes.external.gateways) public; };
      };
    };
  };
  # The same lab with the base lab's two nodes back.
  withNodes = mkTestLab (base // { replace = { }; });

  # One case per capability only nixlab's own cluster has: a setting that
  # needs it, refused with the capability's title.
  ownCases = {
    sso = errorsOf { overrides.sso.enable = true; };
    dns = errorsOf { overrides.dns.enable = true; };
    vpn = errorsOf { overrides.vpn.enable = true; };
    certificates = errorsOf { overrides.cloudflare.enable = true; };
    gateway = errorsOf { overrides.ingress.enable = true; };
    layers = errorsOf { overrides.storage.enable = true; };
    monitoring = errorsOf { overrides.monitoring.enable = true; };
    backups = errorsOf { overrides.backups.enable = true; };
    machines = withNodes.errors;
  };
  own = lib.attrNames (lib.filterAttrs (_: c: c.own) capabilities);

  # The machines' tools, built for this lab.
  tools = mkTools { inherit (testLabArgs base) vars; };

  page = builtins.readFile ../../docs/running-apps-on-your-cluster.md;
in
{
  external-cluster = expect "external-cluster" [
    (is (
      lab.nixosConfigurations == { } && renders lab
    ) "no machines: nothing for nixlab to install, and the render works (nixlab render)")
    (is
      (
        lib.sort lib.lessThan appNames == [
          "site"
          "whoami"
        ]
      )
      "the render has the apps and nothing else: no GitOps controller, gateway, cert-manager, DNS, VPN, storage, load balancer"
    )
    (is (
      lib.intersectLists (lib.attrValues d.namespaces) (
        lib.unique (map (o: o.metadata.namespace or o.metadata.name) objects)
      ) == [ ]
    ) "none of nixlab's core namespaces")
    (is (
      ofKind "Middleware" == [ ] && ofKind "Gateway" == [ ]
    ) "no gateway of nixlab's, nor its lan allow-list: who reaches your gateway is yours")
    (is (
      (route "whoami").spec.parentRefs == [
        {
          name = "internal";
          namespace = "gateways";
        }
      ]
    ) "a lan app's route attaches to your lan gateway (any listener: no sectionName)")
    (is (
      (route "site").spec.parentRefs == [
        {
          name = "public";
          namespace = "gateways";
          sectionName = "https";
        }
      ]
    ) "a public app's route to your public gateway, on its listener")
    (is (
      ofKind "PersistentVolumeClaim" != [ ]
      && lib.all (p: p.spec.storageClassName == "fast-ssd") (ofKind "PersistentVolumeClaim")
    ) "every volume on your storage class")
    (is (
      lib.elem "gateways" (allowedInto "whoami") && lib.elem "envoy-gateway-system" (allowedInto "site")
    ) "isolation lets in your gateway's pods: the Gateway's namespace, or its podNamespace")
    (is (
      env.applications.whoami.syncPolicy.managedNamespaceMetadata.labels."example.org/team" == "homelab"
      && lib.hasInfix "example.org/team" env.nixidy.extraFiles."flux-apps/Namespace-whoami.yaml".text
    ) "your namespace labels on every app's namespace (Argo CD's managed metadata, Flux's Namespaces)")
    (is (
      env.nixidy.extraFiles ? "flux-apps/Kustomization-whoami.yaml"
      && env.nixidy.extraFiles ? "flux-apps/GitRepository-nixlab.yaml"
      && !(env.nixidy.extraFiles ? "flux-apps/Namespace-flux-system.yaml")
      && d.flux
      && !d.layers.gitops
    ) "your Flux syncs flux-apps/ (its GitRepository, a Kustomization per app), not Flux of nixlab's")
    (is (
      let
        argo = mkTestLab (with' {
          overrides.kubernetes.external.gitops = "argocd";
        });
      in
      argo.vars._nixlab.derived.argocd
      && !(argo.nixidyEnv.config.applications ? argocd)
      && !(argo.nixidyEnv.config.applications ? flux)
    ) "your Argo CD syncs the app-of-apps, with no Argo CD of nixlab's")
  ];

  external-cluster-refusals = expect "external-cluster-refusals" [
    (is (lib.all (c: lib.any (lib.hasInfix "needs ${capabilities.${c}.title} (") (ownCases.${c} or [ ]))
      own
    ) "every capability only nixlab's own cluster has: a setting that needs it is refused, naming it")
    (is (
      lib.sort lib.lessThan (lib.attrNames ownCases) == lib.sort lib.lessThan own
    ) "(a case for each of them, no more)")
    (is (refusedFor { overrides.sso.enable = true; } "sso.enable = false") "with the fix")
    (is (refusedFor {
      overrides.apps.whoami = {
        enable = true;
        runtime = "native";
      };
    } "apps.whoami.runtime: needs Machines") "an app natively: refused")
    (is (refusedFor {
      overrides.kubernetes.enable = false;
    } "kubernetes.enable stays true") "your cluster runs Kubernetes")
    (is (refusedFor {
      overrides.kubernetes.external.storageClass = null;
    } "kubernetes.external.storageClass: name the storage class") "a storage class is needed")
    (is (refusedFor
      {
        overrides.kubernetes.external.gateways.vpn = {
          name = "x";
          namespace = "y";
        };
      }
      "kubernetes.external.gateways.vpn: there's no exposure level"
    ) "a gateway only for a routed level")
    (is (lib.any (lib.hasInfix "needs the VPN (nixlab's own WireGuard)") (d.exposure.errors "x" "vpn")) "exposure = \"vpn\": refused")
    (is (
      lib.any (lib.hasInfix "kubernetes.external.gateways.lan") (
        (mkTestLab noLanArgs).vars._nixlab.derived.exposure.errors "x" "lan"
      )
      && refused noLanArgs
    ) "a level without your gateway: its apps refused, naming the setting")
    (is
      (
        let
          sealed = {
            extraAppModules = base.extraAppModules ++ [
              {
                applications.sealed = {
                  namespace = "sealed";
                  sopsDecrypt = true;
                };
              }
            ];
          };
        in
        refused (base // sealed)
        && !(refused (with' { overrides.kubernetes.external.sops = true; } // sealed))
      )
      "an app with SOPS-encrypted Secrets: refused until your GitOps controller decrypts them (kubernetes.external.sops)"
    )
  ];

  # nixlab install/add-node/grow refuse: there are no machines of nixlab's.
  external-cluster-tools = testLib.mkSandboxTest {
    name = "external-cluster-tools";
    runtimeInputs = [
      tools.install
      tools.add-node
      tools.grow
      pkgs.gnugrep
    ];
    setup = "cd $HOME";
    steps =
      map
        (cmd: {
          desc = "nixlab ${cmd} refuses, saying why";
          succeed = "! nixlab-${cmd} n1 root@192.0.2.1 2>err && grep -q 'kubernetes.external.enable' err && grep -q 'nixlab render' err";
        })
        [
          "install"
          "add-node"
          "grow"
        ];
  };

  # The docs' capability table names every capability, and the setting
  # that provides each one that any cluster can have.
  external-cluster-docs = expect "external-cluster-docs" [
    (is (lib.all
      (c: lib.hasInfix "| ${c.title} |" page && (c.own || lib.hasInfix "`${c.setting}`" page))
      (lib.attrValues capabilities)
    ) "docs/running-apps-on-your-cluster.md: a row per capability, with its setting")
  ];
}
