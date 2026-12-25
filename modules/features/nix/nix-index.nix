# This file is auto-generated from configuration.org.
# Do not edit directly.

{ ... }:
{
  flake.modules.homeManager.nix-index =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.programs.nix-index;

      updateDatabase = pkgs.writeShellApplication {
        name = "update-nix-index-database";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
          config.programs.nix-index.package
        ];
        text = ''
          dir=$1
          asset=index-${pkgs.stdenv.hostPlatform.system}-small
          fetch=(curl --fail --silent --show-error --location --retry 5 --retry-all-errors --max-time 300)

          release=$("''${fetch[@]}" https://api.github.com/repos/nix-community/nix-index-database/releases/latest)
          read -r url digest < <(
            jq -r --arg name "$asset" \
              '.assets[] | select(.name == $name) | "\(.browser_download_url) \(.digest)"' <<< "$release"
          ) || {
            echo "the latest release has no $asset" >&2
            exit 1
          }
          [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || {
            echo "no usable SHA-256 digest for $asset: $digest" >&2
            exit 1
          }
          sum=''${digest#sha256:}

          if [[ -e $dir/files ]] && sha256sum --check --status <<< "$sum  $dir/files"; then
            exit 0
          fi

          mkdir -p "$dir"
          tmp=$(mktemp -d "$dir/update.XXXXXX")
          trap 'rm -rf "$tmp"' EXIT

          "''${fetch[@]}" --output "$tmp/files" "$url"
          sha256sum --check --quiet <<< "$sum  $tmp/files"
          [[ -n $(nix-locate --db "$tmp" --minimal --whole-name --at-root /bin/hello) ]] || {
            echo "nix-locate finds nothing in the new database" >&2
            exit 1
          }
          mv "$tmp/files" "$dir/files"
        '';
      };

      command = [
        (lib.getExe updateDatabase)
        "${config.xdg.cacheHome}/nix-index"
      ];
    in
    {
      options.my.programs.nix-index.enable =
        lib.mkEnableOption "nix-index with a weekly downloaded database";

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          { programs.nix-index.enable = true; }

          (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
            systemd.user.services.nix-index-database = {
              Unit.Description = "Update the nix-index database";
              Service = {
                Type = "oneshot";
                ExecStart = lib.escapeShellArgs command;
              };
            };

            systemd.user.timers.nix-index-database = {
              Unit.Description = "Update the nix-index database weekly";
              Timer = {
                # Persistent does not fire on a timer's first activation, so a
                # new host would otherwise wait up to a week for a database.
                OnActiveSec = "1min";
                OnCalendar = "weekly";
                Persistent = true;
              };
              Install.WantedBy = [ "timers.target" ];
            };
          })

          (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
            launchd.agents.nix-index-database = {
              enable = true;
              config = {
                ProgramArguments = command;
                RunAtLoad = true;
                StartCalendarInterval = [
                  {
                    Weekday = 1;
                    Hour = 12;
                    Minute = 0;
                  }
                ];
                StandardOutPath = "${config.home.homeDirectory}/Library/Logs/nix-index-database/stdout";
                StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/nix-index-database/stderr";
              };
            };
          })
        ]
      );
    };
}
