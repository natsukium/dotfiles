{ ... }:
{
  # darwin-module.nix is written against nix-darwin's conventions rather than
  # this repository's my.* namespace so it can be proposed upstream unchanged.
  flake.modules.darwin.paperless.imports = [
    ./darwin-module.nix
    ./common.nix
  ];
  flake.modules.nixos.paperless.imports = [
    ./common.nix
    ./api-token.nix
  ];

  flake.modules.darwin.paperless-gpt = ./gpt/darwin.nix;
  flake.modules.nixos.paperless-gpt = ./gpt/nixos.nix;

  flake.modules.nixos.paperless-gdrive = ./gdrive.nix;
  flake.modules.nixos.paperless-contacts = ./contacts.nix;

  perSystem =
    { pkgs, ... }:
    let
      paperless-gpt = pkgs.callPackage ./gpt/package.nix { };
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
