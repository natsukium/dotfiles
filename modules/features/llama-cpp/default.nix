{ ... }:
{
  # Mirrors the NixOS services.llama-cpp module so it can be proposed to
  # nix-darwin unchanged.
  flake.modules.darwin.llama-cpp = ./darwin-module.nix;
}
