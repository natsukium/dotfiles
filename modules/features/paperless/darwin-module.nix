{
  config,
  options,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.paperless;
  pythonPkgs = cfg.package.python.pkgs;
  defaultUser = "_paperless";
  defaultFont = "${pkgs.liberation_ttf}/share/fonts/truetype/LiberationSerif-Regular.ttf";

  enableRedis = !(cfg.settings ? PAPERLESS_REDIS);
  redisSocket = "${cfg.dataDir}/redis/redis.sock";
  redisConfig = pkgs.writeText "paperless-redis.conf" ''
    port 0
    unixsocket ${redisSocket}
    unixsocketperm 700
    dir ${cfg.dataDir}/redis
  '';

  secretKeyFile = "${cfg.dataDir}/paperless-secret-key.env";
  versionFile = "${cfg.dataDir}/src-version";
  logDir = "${cfg.dataDir}/log";

  extraPythonPath = pythonPkgs.makePythonPath (cfg.extraPythonPackages pythonPkgs);

  env = {
    PAPERLESS_DATA_DIR = cfg.dataDir;
    PAPERLESS_MEDIA_ROOT = cfg.mediaDir;
    PAPERLESS_CONSUMPTION_DIR = cfg.consumptionDir;
    PAPERLESS_THUMBNAIL_FONT_NAME = defaultFont;
    GRANIAN_HOST = cfg.address;
    GRANIAN_PORT = toString cfg.port;
    GRANIAN_WORKERS_KILL_TIMEOUT = "60";
    # django-allauth goes through python-requests, which ignores the system trust store.
    REQUESTS_CA_BUNDLE = "/etc/ssl/certs/ca-certificates.crt";
  }
  // lib.optionalAttrs (config.time.timeZone != null) {
    PAPERLESS_TIME_ZONE = config.time.timeZone;
  }
  // lib.optionalAttrs enableRedis {
    PAPERLESS_REDIS = "unix://${redisSocket}";
  }
  // lib.optionalAttrs (cfg.settings.PAPERLESS_AI_ENABLED or true) {
    TIKTOKEN_CACHE_DIR = cfg.package.tiktokenCacheDir;
  }
  // lib.optionalAttrs cfg.openMPThreadingWorkaround {
    OMP_NUM_THREADS = "1";
  }
  // lib.optionalAttrs (cfg.extraPythonPackages pythonPkgs != [ ]) {
    PYTHONPATH = extraPythonPath;
  }
  // (lib.mapAttrs (
    _: s:
    if lib.isDerivation s then
      toString s
    else if (lib.isAttrs s || lib.isList s) then
      builtins.toJSON s
    else if lib.isBool s then
      lib.boolToString s
    else
      toString s
  ) cfg.settings);

  # launchd has neither EnvironmentFile nor LoadCredential, so every entry point
  # goes through this wrapper to pick up the generated secret key and the
  # user-supplied environment file before exec'ing the real command.
  withEnv = pkgs.writeShellScript "paperless-with-env" ''
    set -o allexport
    ${lib.toShellVars env}
    ${lib.optionalString (
      cfg.environmentFile != null
    ) "source ${lib.escapeShellArg cfg.environmentFile}"}
    if [[ -z "''${PAPERLESS_SECRET_KEY:-}" && -e '${secretKeyFile}' ]]; then
      source '${secretKeyFile}'
    fi
    set +o allexport
    cd '${cfg.dataDir}'
    exec "$@"
  '';

  paperlessManageScript = pkgs.writeShellScriptBin "paperless-manage" ''
    case "$(/usr/bin/id -un)" in
      root)
        exec /usr/bin/sudo -u ${lib.escapeShellArg cfg.user} -- ${withEnv} ${lib.getExe cfg.package} "$@" ;;
      ${lib.escapeShellArg cfg.user})
        exec ${withEnv} ${lib.getExe cfg.package} "$@" ;;
      *)
        echo "Aborting, paperless-manage must be run as 'root' or user '${cfg.user}'!" >&2
        echo "You may wish to rerun this with 'sudo'" >&2
        exit 2 ;;
    esac
  '';

  # launchd cannot order jobs, so the scheduler takes the role of systemd's
  # preStart: it migrates and records the package version, and every other job
  # blocks on that record. Without the wait, web and the consumer would run
  # against an unmigrated schema right after an upgrade.
  waitForMigration = ''
    until [[ "$(cat '${versionFile}' 2>/dev/null)" == ${lib.escapeShellArg cfg.package.version} ]]; do
      sleep 2
    done
  '';

  initScript = ''
    if [[ -z "''${PAPERLESS_SECRET_KEY:-}" && ! -e '${secretKeyFile}' ]]; then
      (umask 077; printf 'PAPERLESS_SECRET_KEY=%s\n' "$(LC_ALL=C tr -dc A-Za-z0-9 < /dev/urandom | head -c64)" > '${secretKeyFile}')
    fi
    [[ -e '${secretKeyFile}' ]] || touch '${secretKeyFile}'
    set -o allexport
    source '${secretKeyFile}'
    set +o allexport

    if [[ "$(cat '${versionFile}' 2>/dev/null)" != ${lib.escapeShellArg cfg.package.version} ]]; then
      ${lib.getExe cfg.package} migrate
      ${lib.getExe cfg.package} document_index reindex --if-needed --no-progress-bar
      echo ${lib.escapeShellArg cfg.package.version} > '${versionFile}'
    fi

    ${lib.optionalString (cfg.passwordFile != null) ''
      # Secret managers on nix-darwin (sops-nix, agenix) install secrets in
      # postActivation or from their own RunAtLoad job, so on a fresh deploy
      # or at boot this job can start before the file exists.
      until [[ -r ${lib.escapeShellArg cfg.passwordFile} ]]; do
        sleep 2
      done
      PAPERLESS_ADMIN_PASSWORD=$(cat ${lib.escapeShellArg cfg.passwordFile})
      export PAPERLESS_ADMIN_PASSWORD
    ''}
    if [[ -n "''${PAPERLESS_ADMIN_PASSWORD-}" ]]; then
      export PAPERLESS_ADMIN_USER="''${PAPERLESS_ADMIN_USER:-admin}"
      superuserState="$PAPERLESS_ADMIN_USER:$PAPERLESS_ADMIN_PASSWORD"
      superuserStateFile='${cfg.dataDir}/superuser-state'
      if [[ $(cat "$superuserStateFile" 2>/dev/null) != "$superuserState" ]]; then
        ${lib.getExe cfg.package} manage_superuser
        (umask 077; echo "$superuserState" > "$superuserStateFile")
      fi
    fi
  '';

  # withEnv would overwrite a PYTHONPATH set through launchd, so the web job
  # passes its own after the environment has been loaded.
  webPythonPath = lib.concatStringsSep ":" (
    lib.optional (env ? PYTHONPATH) env.PYTHONPATH
    ++ [
      "${pythonPkgs.makePythonPath cfg.package.passthru.dependencies}:${cfg.package}/lib/paperless-ngx/src"
    ]
  );

  mkDaemon =
    name:
    { script }:
    {
      inherit script;
      serviceConfig = {
        UserName = cfg.user;
        GroupName = cfg.group;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 10;
        Umask = 63; # 0077
        StandardOutPath = "${logDir}/${name}.log";
        StandardErrorPath = "${logDir}/${name}.log";
      };
    };
in
{
  options.services.paperless = {
    enable = lib.mkEnableOption "Paperless-ngx";

    package = lib.mkPackageOption pkgs "paperless-ngx" { } // {
      apply =
        pkg:
        pkg.override {
          tesseract5 = pkg.tesseract5.override {
            enableLanguages =
              if cfg.tesseractLanguages != null then
                lib.unique (
                  [
                    "equ"
                    "osd"
                    "eng"
                  ]
                  ++ cfg.tesseractLanguages
                )
              else
                null;
          };
        };
    };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/paperless";
      description = "Directory to store the Paperless data.";
    };

    mediaDir = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.dataDir}/media";
      defaultText = lib.literalExpression ''"''${dataDir}/media"'';
      description = "Directory to store the Paperless documents.";
    };

    consumptionDir = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.dataDir}/consume";
      defaultText = lib.literalExpression ''"''${dataDir}/consume"'';
      description = "Directory from which new documents are imported.";
    };

    consumptionDirIsPublic = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether all users can write to the consumption dir.";
    };

    passwordFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/run/keys/paperless-password";
      description = ''
        A file containing the superuser password. It must be readable by
        {option}`services.paperless.user`.

        If unset, create a superuser manually with `paperless-manage createsuperuser`.
        The default superuser name is `admin`; change it with
        {option}`services.paperless.settings.PAPERLESS_ADMIN_USER`.
      '';
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Web interface address.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 28981;
      description = "Web interface port.";
    };

    settings = lib.mkOption {
      type = lib.types.submodule {
        freeformType =
          with lib.types;
          attrsOf (
            let
              typeList = [
                bool
                float
                int
                str
                path
                package
              ];
            in
            oneOf (
              typeList
              ++ [
                (listOf (oneOf typeList))
                (attrsOf (oneOf typeList))
              ]
            )
          );
      };
      default = { };
      description = ''
        Extra paperless config options.

        See [the documentation](https://docs.paperless-ngx.com/configuration/) for available options.
        Settings declared as lists or attrsets are serialised into JSON strings.
      '';
      example = {
        PAPERLESS_OCR_LANGUAGE = "jpn+eng";
        PAPERLESS_CONSUMER_IGNORE_PATTERN = [
          ".DS_Store/*"
          "._*"
        ];
      };
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = defaultUser;
      description = ''
        User under which Paperless runs. If left as the default, the user is
        created on activation; otherwise it must already exist.
      '';
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = defaultUser;
      description = ''
        Primary group under which Paperless runs. If left as the default, the
        group is created on activation; otherwise it must already exist.
      '';
    };

    tesseractLanguages = lib.mkOption {
      type = with lib.types; nullOr (listOf str);
      default =
        if cfg.settings ? PAPERLESS_OCR_LANGUAGE then
          lib.splitString "+" cfg.settings.PAPERLESS_OCR_LANGUAGE
        else
          null;
      defaultText = lib.literalExpression ''
        lib.splitString "+" config.services.paperless.settings.PAPERLESS_OCR_LANGUAGE
        # or null if setting is unset
      '';
      example = [
        "jpn"
        "eng"
      ];
      description = ''
        Languages to build into Tesseract. `null` includes all languages and may use
        binary-cached packages. A smaller list reduces closure size but forces
        tesseract, ocrmypdf and paperless-ngx to be built locally.

        `eng`, `equ` and `osd` are always included.
      '';
    };

    openMPThreadingWorkaround =
      lib.mkEnableOption ''
        a workaround for document classifier timeouts by setting `OMP_NUM_THREADS` to `1`.
        See https://github.com/NixOS/nixpkgs/issues/240591
      ''
      // lib.mkOption { default = true; };

    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/run/secrets/paperless";
      description = ''
        Path to a shell-sourceable file of extra paperless config options, for
        secrets that must stay out of the Nix store. It must be readable by
        {option}`services.paperless.user`.
      '';
    };

    exporter = {
      enable = lib.mkEnableOption "regular automatic document exports";

      directory = lib.mkOption {
        type = lib.types.str;
        default = cfg.dataDir + "/export";
        defaultText = lib.literalExpression "\${config.services.paperless.dataDir}/export";
        description = "Directory to store export.";
      };

      startCalendarInterval = lib.mkOption {
        type = with lib.types; nullOr (listOf (attrsOf int));
        default = [
          {
            Hour = 1;
            Minute = 30;
          }
        ];
        description = ''
          When to run the exporter, in launchd `StartCalendarInterval` form.
          `null` disables the schedule.
        '';
      };

      settings = lib.mkOption {
        type = with lib.types; attrsOf anything;
        default = {
          "no-progress-bar" = true;
          "no-color" = true;
          "compare-checksums" = true;
          "delete" = true;
        };
        description = "Settings to pass to the document exporter as CLI arguments.";
      };
    };

    extraPythonPackages = lib.mkOption {
      type = with lib.types; functionTo (listOf package);
      default = _: [ ];
      defaultText = lib.literalExpression "_: [ ]";
      description = "Additional Python packages to add to Paperless-ngx' Python environment, e.g. plugins.";
    };

    manage = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "The `paperless-manage` wrapper script.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        services.paperless.manage = paperlessManageScript;
        environment.systemPackages = [ paperlessManageScript ];

        users = lib.mkIf (cfg.user == defaultUser) {
          users.${defaultUser} = {
            uid = config.ids.uids.${defaultUser};
            gid = config.ids.gids.${defaultUser};
            home = cfg.dataDir;
            shell = "/usr/bin/false";
            description = "System user for Paperless-ngx";
          };
          groups.${defaultUser} = {
            gid = config.ids.gids.${defaultUser};
            description = "System group for Paperless-ngx";
          };
          knownUsers = [ defaultUser ];
          knownGroups = [ defaultUser ];
        };

        ids.uids.${defaultUser} = lib.mkDefault 536;
        ids.gids.${defaultUser} = lib.mkDefault 536;

        # launchd has no tmpfiles equivalent, and the jobs run unprivileged, so
        # the directories must exist before the jobs are (re)loaded.
        system.activationScripts.launchd.text = lib.mkBefore ''
          install -d -m 700 -o ${cfg.user} -g ${cfg.group} \
            '${cfg.dataDir}' '${cfg.dataDir}/index' '${cfg.dataDir}/redis' '${logDir}' '${cfg.mediaDir}'
          install -d ${
            if cfg.consumptionDirIsPublic then "-m 777" else "-m 700 -o ${cfg.user} -g ${cfg.group}"
          } '${cfg.consumptionDir}'
          ${lib.optionalString cfg.exporter.enable "install -d -m 700 -o ${cfg.user} -g ${cfg.group} '${cfg.exporter.directory}'"}
        '';

        launchd.daemons = {
          paperless-scheduler = mkDaemon "scheduler" {
            script = ''
              ${withEnv} ${pkgs.writeShellScript "paperless-init" initScript}
              exec ${withEnv} ${cfg.package}/bin/celery --app paperless beat --loglevel INFO
            '';
          };

          paperless-task-queue = mkDaemon "task-queue" {
            script = ''
              ${waitForMigration}
              exec ${withEnv} ${cfg.package}/bin/celery --app paperless worker --loglevel INFO
            '';
          };

          paperless-consumer = mkDaemon "consumer" {
            script = ''
              ${waitForMigration}
              exec ${withEnv} ${lib.getExe cfg.package} document_consumer
            '';
          };

          paperless-web = mkDaemon "web" {
            script = ''
              ${waitForMigration}
              exec ${withEnv} /usr/bin/env PYTHONPATH=${lib.escapeShellArg webPythonPath} \
                ${lib.getExe pythonPkgs.granian} --interface asginl --ws paperless.asgi:application
            '';
          };
        }
        // lib.optionalAttrs enableRedis {
          paperless-redis = mkDaemon "redis" {
            script = "exec ${lib.getExe' pkgs.redis "redis-server"} ${redisConfig}";
          };
        };
      }

      (lib.mkIf cfg.exporter.enable {
        services.paperless.exporter.settings = lib.mapAttrs (
          _: v: lib.mkDefault v
        ) options.services.paperless.exporter.settings.default;

        launchd.daemons.paperless-exporter = {
          script = ''
            exec ${withEnv} ${lib.getExe cfg.package} document_exporter ${lib.escapeShellArg cfg.exporter.directory} ${
              lib.cli.toCommandLineShellGNU { } cfg.exporter.settings
            }
          '';
          serviceConfig = {
            UserName = cfg.user;
            GroupName = cfg.group;
            StandardOutPath = "${logDir}/exporter.log";
            StandardErrorPath = "${logDir}/exporter.log";
          }
          // lib.optionalAttrs (cfg.exporter.startCalendarInterval != null) {
            StartCalendarInterval = cfg.exporter.startCalendarInterval;
          };
        };
      })
    ]
  );
}
