{
  config,
  lib,
  pkgs,
  ...
}:

{
  # lib.mkOrder config.nixlab.order.packages.base: explicit merge order
  # (lib/helpers/order.nix) for environment.systemPackages, written from
  # several files.
  environment.systemPackages = lib.mkOrder config.nixlab.order.packages.base (
    with pkgs;
    [
      vim
      git
      k9s
      curl
      wget
      jq
      htop
      tree
      unzip
      dnsutils
      gnutls
      sops
      age
      colmena
      wireguard-tools
    ]
  );
}
