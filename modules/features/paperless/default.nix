{ ... }:
{
  # Written against nix-darwin's conventions rather than this repository's
  # my.* namespace so it can be proposed upstream unchanged.
  flake.modules.darwin.paperless = ./darwin-module.nix;
  flake.modules.darwin.paperless-gpt = ./paperless-gpt-darwin-module.nix;
  flake.modules.nixos.paperless-gpt = ./paperless-gpt-nixos-module.nix;

  flake.modules.nixos.paperless-contacts = ./contacts.nix;

  perSystem =
    { pkgs, ... }:
    let
      paperless-gpt = pkgs.callPackage ./paperless-gpt.nix { };
    in
    {
      # Flake outputs so Renovate can run nix-update on them; the web app is
      # a separate derivation with its own dependency hash.
      packages = {
        inherit paperless-gpt;
        paperless-gpt-web = paperless-gpt.webApp;
      };
    };
}
