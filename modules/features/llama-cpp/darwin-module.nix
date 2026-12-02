{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.llama-cpp;
  defaultUser = "_llama-cpp";
in
{
  options.services.llama-cpp = {
    enable = lib.mkEnableOption "the llama.cpp server";

    package = lib.mkPackageOption pkgs "llama-cpp" { };

    model = lib.mkOption {
      type = with lib.types; nullOr path;
      default = null;
      example = "/models/mistral-instruct-7b/ggml-model-q4_0.gguf";
      description = ''
        Model path. Leave it null to fetch the model with `-hf` in
        {option}`services.llama-cpp.extraFlags` instead; downloads are kept in
        {option}`services.llama-cpp.stateDir`.
      '';
    };

    extraFlags = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [
        "-hf"
        "ggml-org/gemma-4-31B-it-GGUF:Q8_0"
        "-c"
        "16384"
      ];
      description = "Extra flags passed to llama-server.";
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      example = "0.0.0.0";
      description = "IP address the server listens on.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Listen port for the server.";
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/llama-cpp";
      description = "Directory holding models downloaded with `-hf` and the server log.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.${defaultUser} = {
      uid = config.ids.uids.${defaultUser};
      gid = config.ids.gids.${defaultUser};
      home = cfg.stateDir;
      shell = "/usr/bin/false";
      description = "System user for the llama.cpp server";
    };
    users.groups.${defaultUser} = {
      gid = config.ids.gids.${defaultUser};
      description = "System group for the llama.cpp server";
    };
    users.knownUsers = [ defaultUser ];
    users.knownGroups = [ defaultUser ];

    ids.uids.${defaultUser} = lib.mkDefault 537;
    ids.gids.${defaultUser} = lib.mkDefault 537;

    system.activationScripts.launchd.text = lib.mkBefore ''
      install -d -m 700 -o ${defaultUser} -g ${defaultUser} '${cfg.stateDir}'
    '';

    launchd.daemons.llama-cpp = {
      command = lib.escapeShellArgs (
        [
          (lib.getExe' cfg.package "llama-server")
          "--host"
          cfg.host
          "--port"
          (toString cfg.port)
        ]
        ++ lib.optionals (cfg.model != null) [
          "-m"
          cfg.model
        ]
        ++ cfg.extraFlags
      );
      serviceConfig = {
        UserName = defaultUser;
        GroupName = defaultUser;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 10;
        EnvironmentVariables = {
          HOME = cfg.stateDir;
          LLAMA_CACHE = "${cfg.stateDir}/cache";
        };
        StandardOutPath = "${cfg.stateDir}/llama-server.log";
        StandardErrorPath = "${cfg.stateDir}/llama-server.log";
      };
    };
  };
}
