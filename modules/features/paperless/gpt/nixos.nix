{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.paperless-gpt;
  stateDir = "/var/lib/paperless-gpt";
in
{
  imports = [ ./options.nix ];

  config = lib.mkIf cfg.enable {
    systemd.services.paperless-gpt = {
      description = "paperless-gpt";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = {
        GIN_MODE = "release";
        PAPERLESS_GPT_CACHE_DIR = "/var/cache/paperless-gpt";
      }
      // cfg.settings;
      # The binary resolves default_prompts/, prompts/, config/ and db/
      # against its working directory.
      preStart = ''
        ln -sfn ${cfg.package}/share/paperless-gpt/default_prompts default_prompts
        mkdir -p prompts
        ${lib.concatStrings (
          lib.mapAttrsToList (name: file: ''
            install -m 644 ${file} prompts/${lib.escapeShellArg name}
          '') cfg.prompts
        )}
      '';
      serviceConfig = {
        ExecStart = lib.getExe cfg.package;
        DynamicUser = true;
        StateDirectory = "paperless-gpt";
        StateDirectoryMode = "0700";
        CacheDirectory = "paperless-gpt";
        WorkingDirectory = stateDir;
        EnvironmentFile = lib.optional (cfg.environmentFile != null) cfg.environmentFile;
        Restart = "on-failure";
        UMask = "0077";

        CapabilityBoundingSet = "";
        LockPersonality = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
      };
    };
  };
}
