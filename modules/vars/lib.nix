# The settings evaluation's own `lib`: nixpkgs' with the shared library as
# lib.nixlab (lib/: its net helpers, nixlab.core's providers for the
# options' enums, the catalog's entries and its settings' contracts).
# Every module of the settings evaluation (modules/vars/options.nix,
# derived/, every feature's options.nix: nixlab.modules.vars) reads the
# library from it, not from a module argument threaded in through
# specialArgs: an option's type is declared before any `config` exists,
# so it can't come from `config` either, and `lib` is what every module
# already gets (docs/architecture-direction.md, step F).
{ lib, nixlab }:

lib.extend (_: _: { inherit nixlab; })
