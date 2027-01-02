{ ... }:
{
  flake.modules.nixos.pocket-id =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib) mkEnableOption mkIf;
      cfg = config.my.services.pocket-id;

      domain = "id.home.natsukium.com";
      port = 1411;

      inherit (config.services.pocket-id) dataDir;
      database = "${dataDir}/data/pocket-id.db";
      stage = "/var/backup/pocket-id";
    in
    {
      options.my.services.pocket-id.enable =
        mkEnableOption "Pocket ID, the passkey login for home services";

      config = mkIf cfg.enable {
        services.pocket-id = {
          enable = true;
          settings = {
            APP_URL = "https://${domain}";
            HOST = "127.0.0.1";
            PORT = port;
            TRUST_PROXY = true;
            ANALYTICS_DISABLED = true;
          };
          credentials.ENCRYPTION_KEY = config.sops.secrets.pocket-id-encryption-key.path;
        };

        services.caddy.virtualHosts.${domain}.extraConfig = ''
          reverse_proxy localhost:${toString port}
        '';

        # The live database is in WAL mode, so a plain copy can be torn.
        my.services.restic.backups.pocket-id = {
          paths = [
            dataDir
            "${stage}/pocket-id.db"
          ];
          exclude = [ "${database}*" ];
          prepare = ''
            # sqlite3 would create a missing database and back up an empty one.
            test -f ${database}
            ${pkgs.coreutils}/bin/install -d -m 0700 -o pocket-id -g pocket-id ${stage}
            ${pkgs.util-linux}/bin/runuser -u pocket-id -- \
              ${lib.getExe pkgs.sqlite} ${database} ".backup '${stage}/pocket-id.db'"
          '';
        };

        sops.secrets.pocket-id-encryption-key.sopsFile = ./secrets.yaml;
      };
    };
}
