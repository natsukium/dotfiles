{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.paperless-gpt;
  defaultUser = "_paperless-gpt";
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

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/paperless-gpt";
      description = "Working directory holding the database, UI settings, prompts and the log.";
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
      type = with lib.types; nullOr str;
      default = null;
      example = "/run/secrets/paperless-gpt.env";
      description = "File of `KEY=value` lines sourced before start, for secrets.";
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
    users.users.${defaultUser} = {
      uid = config.ids.uids.${defaultUser};
      gid = config.ids.gids.${defaultUser};
      home = cfg.stateDir;
      shell = "/usr/bin/false";
      description = "System user for paperless-gpt";
    };
    users.groups.${defaultUser} = {
      gid = config.ids.gids.${defaultUser};
      description = "System group for paperless-gpt";
    };
    users.knownUsers = [ defaultUser ];
    users.knownGroups = [ defaultUser ];

    ids.uids.${defaultUser} = lib.mkDefault 538;
    ids.gids.${defaultUser} = lib.mkDefault 538;

    services.paperless-gpt.settings.LISTEN_INTERFACE = lib.mkDefault "${cfg.address}:${toString cfg.port}";

    system.activationScripts.launchd.text = lib.mkBefore ''
      install -d -m 700 -o ${defaultUser} -g ${defaultUser} '${cfg.stateDir}'
    '';

    launchd.daemons.paperless-gpt = {
      # The binary resolves default_prompts/, prompts/, config/ and db/
      # against its working directory.
      script = ''
        set -euo pipefail
        cd ${lib.escapeShellArg cfg.stateDir}
        ln -sfn ${cfg.package}/share/paperless-gpt/default_prompts default_prompts
        mkdir -p prompts
        ${lib.concatStrings (
          lib.mapAttrsToList (name: file: ''
            install -m 644 ${file} prompts/${lib.escapeShellArg name}
          '') cfg.prompts
        )}
        ${lib.optionalString (cfg.environmentFile != null) ''
          # sops-nix installs secrets after the job may already have started.
          until [[ -r ${lib.escapeShellArg cfg.environmentFile} ]]; do
            sleep 2
          done
          set -o allexport
          source ${lib.escapeShellArg cfg.environmentFile}
          set +o allexport
        ''}
        exec ${lib.getExe cfg.package}
      '';
      serviceConfig = {
        UserName = defaultUser;
        GroupName = defaultUser;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 10;
        Umask = 63; # 0077
        EnvironmentVariables = {
          GIN_MODE = "release";
        }
        // cfg.settings;
        StandardOutPath = "${cfg.stateDir}/paperless-gpt.log";
        StandardErrorPath = "${cfg.stateDir}/paperless-gpt.log";
      };
    };
  };
}
