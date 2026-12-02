{ ... }:
{
  # Written against nix-darwin's conventions rather than this repository's
  # my.* namespace so it can be proposed upstream unchanged.
  flake.modules.darwin.paperless = ./darwin-module.nix;
}
