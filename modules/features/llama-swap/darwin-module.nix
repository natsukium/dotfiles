{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.llama-swap;
  defaultUser = "_llama-swap";
  settingsFormat = pkgs.formats.yaml { };
  unvalidatedConfigFile = settingsFormat.generate "llama-swap-config.yaml" cfg.settings;

  validateLlamaSwapConfig =
    file:
    pkgs.runCommandLocal "llama-swap-validated-config.yaml"
      {
        inherit file;
        __structuredAttrs = true;
        nativeBuildInputs = [ cfg.package ];
      }
      ''
        llama-swap -validate -config $file
        cp $file $out
      '';

  configFile =
    if cfg.validateConfigFile then
      validateLlamaSwapConfig unvalidatedConfigFile
    else
      unvalidatedConfigFile;
in
{
  options.services.llama-swap = {
    enable = lib.mkEnableOption "the llama-swap service";

    package = lib.mkPackageOption pkgs "llama-swap" { };

    validateConfigFile = lib.mkEnableOption "validating configuration with `llama-swap -validate`" // {
      default = true;
    };

    listenAddress = lib.mkOption {
      type = lib.types.str;
      default = "localhost";
      example = "0.0.0.0";
      description = "Address that llama-swap listens on.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      example = 11343;
      description = "Port that llama-swap listens on.";
    };

    tls = {
      enable = lib.mkEnableOption "TLS encryption";

      certFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        example = "/path/to/cert.pem";
        description = "Path to the TLS certificate file.";
      };

      keyFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        example = "/path/to/key.pem";
        description = "Path to the TLS private key file.";
      };
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/llama-swap";
      description = ''
        Directory holding models that llama-server downloads with `-hf` and
        the service log.
      '';
    };

    settings = lib.mkOption {
      type = lib.types.submodule { freeformType = settingsFormat.type; };
      description = ''
        llama-swap configuration. Refer to the [llama-swap example configuration](https://github.com/mostlygeek/llama-swap/blob/main/docs/config.example.yaml)
        for details on supported values.
      '';
      example = lib.literalExpression ''
        {
          models."some-model".cmd = "''${lib.getExe' pkgs.llama-cpp "llama-server"} --port ''${PORT} -hf ggml-org/gemma-4-31B-it-GGUF:Q8_0";
          peers.vllm = {
            proxy = "http://127.0.0.1:8000";
            models = [ "other-model" ];
          };
        }
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.tls.enable -> cfg.tls.certFile != null;
        message = "Please provide a certificate to use for TLS encryption.";
      }
      {
        assertion = cfg.tls.enable -> cfg.tls.keyFile != null;
        message = "Please provide a private key to use for TLS encryption.";
      }
    ];

    users.users.${defaultUser} = {
      uid = config.ids.uids.${defaultUser};
      gid = config.ids.gids.${defaultUser};
      home = cfg.stateDir;
      shell = "/usr/bin/false";
      description = "System user for llama-swap";
    };
    users.groups.${defaultUser} = {
      gid = config.ids.gids.${defaultUser};
      description = "System group for llama-swap";
    };
    users.knownUsers = [ defaultUser ];
    users.knownGroups = [ defaultUser ];

    ids.uids.${defaultUser} = lib.mkDefault 539;
    ids.gids.${defaultUser} = lib.mkDefault 539;

    system.activationScripts.launchd.text = lib.mkBefore ''
      install -d -m 700 -o ${defaultUser} -g ${defaultUser} '${cfg.stateDir}'
    '';

    launchd.daemons.llama-swap = {
      command = lib.escapeShellArgs (
        [
          (lib.getExe cfg.package)
          "--listen=${cfg.listenAddress}:${toString cfg.port}"
          "--config=${configFile}"
        ]
        ++ lib.optionals cfg.tls.enable [
          "--tls-cert-file=${cfg.tls.certFile}"
          "--tls-key-file=${cfg.tls.keyFile}"
        ]
      );
      serviceConfig = {
        UserName = defaultUser;
        GroupName = defaultUser;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 10;
        WorkingDirectory = cfg.stateDir;
        EnvironmentVariables = {
          HOME = cfg.stateDir;
          LLAMA_CACHE = "${cfg.stateDir}/cache";
        };
        StandardOutPath = "${cfg.stateDir}/llama-swap.log";
        StandardErrorPath = "${cfg.stateDir}/llama-swap.log";
      };
    };
  };
}
