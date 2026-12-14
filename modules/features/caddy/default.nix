{ ... }:
{
  flake.modules.nixos.caddy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib)
        mkEnableOption
        mkIf
        mkOption
        types
        ;
      cfg = config.my.services.caddy.cloudflareDns;
    in
    {
      # *.home.natsukium.com resolves only inside the tailnet, so certificates
      # come from the DNS-01 challenge against Cloudflare instead of HTTP-01.
      options.my.services.caddy.cloudflareDns = {
        enable = mkEnableOption "ACME certificates through Cloudflare's DNS-01 challenge";

        environmentFile = mkOption {
          type = types.path;
          description = ''
            File holding `CLOUDFLARE_API_TOKEN=<token>`, a token with Zone Read
            and DNS Write on the zones Caddy issues certificates for.
          '';
        };
      };

      config = mkIf cfg.enable {
        services.caddy = {
          package = pkgs.callPackage ./package.nix { };
          inherit (cfg) environmentFile;
          # The zone lookup goes to public resolvers because the tailnet resolver
          # answers the SOA query under *.home.natsukium.com, which AdGuard Home
          # rewrites, with NOTIMP.
          globalConfig = ''
            cert_issuer acme {
              dns cloudflare {env.CLOUDFLARE_API_TOKEN}
              resolvers 1.1.1.1 1.0.0.1
            }
          '';
        };
      };
    };

  perSystem =
    { pkgs, ... }:
    {
      # A flake output so Renovate can run nix-update on it: the plugin hash
      # covers a vendored module tree that only a build can recompute.
      packages.caddy-cloudflare = pkgs.callPackage ./package.nix { };
    };
}
