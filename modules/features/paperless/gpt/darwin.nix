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
  imports = [ ./options.nix ];

  options.services.paperless-gpt.stateDir = lib.mkOption {
    type = lib.types.str;
    default = "/var/lib/paperless-gpt";
    description = "Working directory holding the database, UI settings, prompts and the log.";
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
