{ ... }:
{
  flake.modules.homeManager.deepseek-harness =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.services.deepseek-harness;

      # Wrapped rather than set on the service, so that dsh in a shell does not
      # fall back to ~/.dsh.
      package = pkgs.symlinkJoin {
        inherit (cfg.package) pname version meta;
        paths = [ cfg.package ];
        nativeBuildInputs = [ pkgs.makeBinaryWrapper ];
        postBuild = ''
          wrapProgram $out/bin/dsh \
            --set-default DSH_HOME ${lib.escapeShellArg cfg.homeDir}
        '';
      };

      args = [
        (lib.getExe package)
        "web"
        "--no-open"
        "--port"
        (toString cfg.port)
      ]
      ++ lib.optionals (cfg.publicUrl != null) [
        "--public-url"
        cfg.publicUrl
        "--trusted-host"
        (lib.head (lib.match "https?://([^/]+).*" cfg.publicUrl))
      ];
    in
    {
      options.my.services.deepseek-harness = {
        enable = lib.mkEnableOption "the DeepSeek Harness web UI";

        package = lib.mkOption {
          type = lib.types.package;
          default = pkgs.callPackage ./package.nix { };
          defaultText = lib.literalExpression "pkgs.callPackage ./package.nix { }";
        };

        homeDir = lib.mkOption {
          type = lib.types.str;
          default = "${config.xdg.configHome}/dsh";
          defaultText = lib.literalExpression ''"''${config.xdg.configHome}/dsh"'';
          description = ''
            DSH_HOME. It holds settings, credentials and sessions together, and
            the web UI rewrites it, so none of it is managed here.
          '';
        };

        port = lib.mkOption {
          type = lib.types.port;
          default = 3080;
          description = "Loopback port the web UI listens on.";
        };

        publicUrl = lib.mkOption {
          type = lib.types.nullOr (lib.types.strMatching "https?://.+");
          default = null;
          example = "https://dsh.example.com/";
          description = "URL of the reverse proxy in front of the web UI, whose host is then trusted.";
        };
      };

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          { home.packages = [ package ]; }

          (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
            systemd.user.services.deepseek-harness = {
              Unit.Description = "DeepSeek Harness web UI";
              Service = {
                ExecStart = lib.escapeShellArgs args;
                Restart = "on-failure";
                RestartSec = 5;
              };
              Install.WantedBy = [ "default.target" ];
            };
          })

          (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
            launchd.agents.deepseek-harness = {
              enable = true;
              config = {
                ProgramArguments = args;
                EnvironmentVariables.PATH = config.my.launchd.path;
                WorkingDirectory = config.home.homeDirectory;
                KeepAlive = true;
                RunAtLoad = true;
                ThrottleInterval = 30;
                StandardOutPath = "${config.home.homeDirectory}/Library/Logs/deepseek-harness.log";
                StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/deepseek-harness.log";
              };
            };
          })
        ]
      );
    };
}
