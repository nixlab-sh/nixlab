# Where things are on a host (vars.nix hosts), in one place: the system it
# runs (./system-manager.nix: its nightly upgrade) and nixlab deploy-host
# (tools/nodes/deploy-host.nix) both read them.
{
  # Nix, as NixOS's nix-installer installs it (multi-user).
  nixBin = "/nix/var/nix/profiles/default/bin";
  # system-manager's generations: the current one is what runs.
  profile = "/nix/var/nix/profiles/system-manager-profiles";
  # The host's own age key (never yours): made on the host by deploy-host,
  # its public key a recipient of secrets/k8s/ (nixlab secrets
  # add-recipient --cluster-only), read by sops-nix there.
  ageKey = "/var/lib/nixlab-host/age.key";
  # Nix's installer, when deploy-host installs it (asked first).
  installer = "https://channels.nixos.org/nix-latest/nix-installer";
}
