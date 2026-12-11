{ ... }:
{
  # Mirrors the NixOS services.llama-swap module so it can be proposed to
  # nix-darwin unchanged.
  flake.modules.darwin.llama-swap = ./darwin-module.nix;
}
