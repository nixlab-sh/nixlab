# Where things are on a host (vars.nix hosts), in one place: the system it
# runs (./system-manager.nix: its nightly upgrade) and nixlab deploy-host
# (tools/nodes/deploy-host.nix) both read them.
{
  # Nix, as NixOS's nix-installer installs it (multi-user).
  nixBin = "/nix/var/nix/profiles/default/bin";
  # system-manager's generations: the current one is what runs.
  profile = "/nix/var/nix/profiles/system-manager-profiles";
  # The host's own age key (never yours): made on the host by deploy-host,
  # its public key a recipient of its own Secrets' copies only (nixlab
  # secrets add-recipient --host), read by sops-nix there.
  ageKey = "/var/lib/nixlab-host/age.key";
  # Each host's own copies of the Secrets its apps read, next to
  # secrets/k8s/: secrets/<this>/<host>/<namespace>/<name>.yaml, encrypted
  # for the lab's recipients and that host's key only (nixlab secrets
  # sync-hosts).
  hostSecrets = "hosts";
  # Nix's installer, when deploy-host installs it (asked first).
  installer = "https://channels.nixos.org/nix-latest/nix-installer";
}
