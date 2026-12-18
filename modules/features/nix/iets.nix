# This file is auto-generated from configuration.org.
# Do not edit directly.

{ ... }:
let
  systemModule =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.nix.iets;
    in
    {
      options.my.nix.iets.enable = lib.mkEnableOption "iets behind Nix's command names";

      config = lib.mkIf cfg.enable {
        nix.package =
          let
            inherit (pkgs) iets nix;
          in
          pkgs.runCommand "iets-classic-${nix.version}"
            {
              passthru = { inherit (nix) pname version; };
              meta.mainProgram = "nix";
            }
            ''
              mkdir -p $out/bin $out/share/iets
              for o in ${toString (map (o: nix.${o}) (lib.intersectLists [ "out" "man" "doc" ] nix.outputs))}; do
                ${lib.getExe pkgs.lndir} -silent $o $out
              done
              # Nix's own bin holds relative links to `nix`, which would resolve to iets here.
              for f in ${nix}/bin/*; do
                ln -sf $f $out/bin/
              done
              echo -n "${nix}/bin" > $out/share/iets/real-nix-bin
              for n in nix-instantiate nix-build nix-eval-jobs nix-shell nix; do
                ln -sf ${lib.getExe iets} $out/bin/$n
              done
            '';
      };
    };
in
{
  flake.modules.nixos.iets = systemModule;
  flake.modules.darwin.iets = systemModule;

  flake.modules.homeManager.iets =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.nix.iets;
    in
    {
      options.my.nix.iets.enable = lib.mkEnableOption "iets and its direnv use_flake";

      config = lib.mkIf cfg.enable {
        home.packages = [ pkgs.iets ];

        programs.direnv.stdlib = ''
          source ${pkgs.iets.src}/nix/direnvrc
        '';
      };
    };
}
