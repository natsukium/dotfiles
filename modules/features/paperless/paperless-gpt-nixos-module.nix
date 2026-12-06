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
  options.services.paperless-gpt = {
    enable = lib.mkEnableOption "paperless-gpt";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./paperless-gpt.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ./paperless-gpt.nix { }";
      description = "The paperless-gpt package to use.";
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address the web UI listens on. paperless-gpt has no authentication of
        its own and holds a Paperless API token, so keep it on loopback unless
        something in front of it authenticates.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Port the web UI listens on.";
    };

    settings = lib.mkOption {
      type = with lib.types; attrsOf str;
      default = { };
      example = {
        PAPERLESS_BASE_URL = "http://127.0.0.1:28981";
        LLM_PROVIDER = "ollama";
        LLM_MODEL = "gemma4:e4b";
      };
      description = ''
        Environment variables for paperless-gpt; see its README for the list.
        Put secrets such as `PAPERLESS_API_TOKEN` in
        {option}`services.paperless-gpt.environmentFile` instead.
      '';
    };

    environmentFile = lib.mkOption {
      type = with lib.types; nullOr path;
      default = null;
      example = "/run/secrets/paperless-gpt.env";
      description = "File in systemd `EnvironmentFile` format, for secrets.";
    };

    prompts = lib.mkOption {
      type = with lib.types; attrsOf path;
      default = { };
      example = lib.literalExpression ''{ "ocr_prompt.tmpl" = ./ocr_prompt.tmpl; }'';
      description = ''
        Prompt templates that replace the defaults, keyed by file name. They
        are copied over the working copies on every start, so edits made in
        the web UI to these prompts do not survive a restart.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.paperless-gpt.settings.LISTEN_INTERFACE = lib.mkDefault "${cfg.address}:${toString cfg.port}";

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
