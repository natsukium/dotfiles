{ ... }:
{
  flake.modules.nixos.renovate =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (lib)
        concatMapStrings
        mapAttrs'
        mapAttrsToList
        mkEnableOption
        mkIf
        mkOption
        mkPackageOption
        nameValuePair
        optional
        optionalString
        types
        ;
      cfg = config.my.services.renovate;
      json = pkgs.formats.json { };

      # Renovate only reports a bad global config when a run starts, which for a
      # timer-driven service means the next fire; I run its validator at build
      # time so a mistake fails the build instead.
      configFile =
        name: instance:
        let
          settings = {
            # Renovate's default is to download its own toolchain at runtime,
            # which only works inside its Containerbase image.
            binarySource = "global";
            baseDir = "/var/lib/renovate-${name}";
            cacheDir = "/var/cache/renovate-${name}";
          }
          // instance.settings;
        in
        if instance.validateSettings then
          pkgs.runCommand "renovate-${name}-config.json"
            {
              nativeBuildInputs = [
                pkgs.jq
                cfg.package
              ];
              value = builtins.toJSON settings;
              passAsFile = [ "value" ];
              preferLocalBuild = true;
            }
            ''
              jq . "$valuePath" > $out
              renovate-config-validator $out
            ''
        else
          json.generate "renovate-${name}-config.json" settings;

      # Renovate can bump a hardcoded `version` in a Nix expression, but the
      # `hash` beside it only follows from fetching the source. This is what a
      # repository's postUpgradeTasks calls to close that gap, so I put it on
      # the path of every instance rather than opting in per repository.
      updateNixHash = pkgs.callPackage ./update-nix-hash.nix { };

      # vllm-metal records which vLLM core and torch nightly each release was
      # built against, so a bump to its wheel URL determines the rest of a uv
      # project's pins; Renovate itself can only move the one URL it tracks.
      syncVllmMetal = pkgs.callPackage ./sync-vllm-metal.nix { };

      mkService =
        name: instance:
        nameValuePair "renovate-${name}" {
          description = "Renovate dependency updater (${name})";
          documentation = [ "https://docs.renovatebot.com/" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          startAt = optional (instance.schedule != null) instance.schedule;

          path = [
            config.nix.package
            config.systemd.package
            pkgs.git
            updateNixHash
            syncVllmMetal
          ]
          ++ optional (instance.githubApp != null) pkgs.gh-token
          ++ instance.runtimePackages;

          environment = {
            RENOVATE_CONFIG_FILE = configFile name instance;
            HOME = "/var/lib/renovate-${name}";
          }
          // instance.environment;

          serviceConfig = {
            Type = "oneshot";
            DynamicUser = true;
            LoadCredential =
              mapAttrsToList (n: v: "SECRET-${n}:${v}") instance.credentials
              ++ optional (instance.githubApp != null) "github-app-key:${instance.githubApp.privateKeyFile}";
            CacheDirectory = "renovate-${name}";
            StateDirectory = "renovate-${name}";

            # Hardening copied from nixpkgs' services.renovate; I keep AF_UNIX
            # open because update-nix-hash prefetches through the Nix daemon
            # socket.
            CapabilityBoundingSet = [ "" ];
            DeviceAllow = [ "" ];
            LockPersonality = true;
            PrivateDevices = true;
            PrivateUsers = true;
            ProcSubset = "pid";
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHome = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectProc = "invisible";
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
              "AF_UNIX"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            SystemCallArchitectures = "native";
            UMask = "0077";
          };

          script = ''
            ${concatMapStrings (n: ''
              ${n}="$(systemd-creds cat 'SECRET-${n}')"
              export ${n}
            '') (builtins.attrNames instance.credentials)}
            ${optionalString (instance.githubApp != null) ''
              # An installation token expires after an hour, so nothing
              # long-lived has to sit on the host for the bot to authenticate.
              RENOVATE_TOKEN="$(gh-token generate \
                --app-id ${toString instance.githubApp.appId} \
                --key "$CREDENTIALS_DIRECTORY/github-app-key" \
                --token-only)"
              export RENOVATE_TOKEN
            ''}
            exec ${lib.getExe cfg.package}
          '';
        };
    in
    {
      # nixpkgs' services.renovate is a single unit, and `platform` is global to
      # a run: one Renovate process cannot cover both GitHub and a Forgejo
      # instance. So I give each instance its own unit, state and credentials,
      # which also keeps one platform's failure off the other's timer and
      # reports it separately through the failed-unit alert.
      options.my.services.renovate = {
        enable = mkEnableOption "self-hosted Renovate";

        package = mkPackageOption pkgs "renovate" { };

        instances = mkOption {
          default = { };
          description = "Renovate runs on this host, one systemd unit each.";
          type = types.attrsOf (
            types.submodule {
              options = {
                settings = mkOption {
                  type = json.type;
                  default = { };
                  description = ''
                    Renovate's global configuration. Secrets belong in
                    {option}`credentials`, since this ends up in the store.
                  '';
                };

                validateSettings = mkOption {
                  type = types.bool;
                  default = true;
                  description = "Whether to run Renovate's config validator over {option}`settings`.";
                };

                credentials = mkOption {
                  type = types.attrsOf types.path;
                  default = { };
                  description = "Environment variables exported to Renovate, read from files.";
                  example = {
                    RENOVATE_TOKEN = "/run/secrets/renovate-token";
                  };
                };

                githubApp = mkOption {
                  type = types.nullOr (
                    types.submodule {
                      options = {
                        appId = mkOption {
                          type = types.int;
                          description = "Numeric ID of the GitHub App.";
                        };

                        privateKeyFile = mkOption {
                          type = types.path;
                          description = "PEM private key issued for the App.";
                        };
                      };
                    }
                  );
                  default = null;
                  description = ''
                    Mint `RENOVATE_TOKEN` from a GitHub App installation before
                    each run, instead of carrying a personal access token.
                  '';
                };

                runtimePackages = mkOption {
                  type = types.listOf types.package;
                  default = [ ];
                  description = "Packages on Renovate's PATH, for managers and postUpgradeTasks.";
                };

                environment = mkOption {
                  type = types.attrsOf types.str;
                  default = { };
                  description = "Extra environment variables for the unit.";
                  example = {
                    LOG_LEVEL = "debug";
                  };
                };

                schedule = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  description = "How often the run fires. See {manpage}`systemd.time(7)`.";
                  example = "hourly";
                };
              };
            }
          );
        };
      };

      config = mkIf cfg.enable {
        systemd.services = mapAttrs' mkService cfg.instances;

        # The bot's own identity, not any one host's: the App key and the two
        # tokens say who Renovate is on GitHub and on Forgejo, and would follow
        # it unchanged to another machine. I leave which instance authenticates
        # with which to the host declaring the instances.
        sops.secrets = {
          renovate-github-app-key.sopsFile = ./secrets.yaml;
          renovate-forgejo-token.sopsFile = ./secrets.yaml;
          renovate-github-com-token.sopsFile = ./secrets.yaml;
        };
      };
    };

  perSystem =
    { pkgs, ... }:
    {
      # Renovate's hash updater parses Nix expressions with regular expressions,
      # so its unit tests are what stands between a parsing regression and a
      # wrong hash committed to a pull request.
      checks.update-nix-hash = (pkgs.callPackage ./update-nix-hash.nix { }).tests.pytest;
      checks.sync-vllm-metal = (pkgs.callPackage ./sync-vllm-metal.nix { }).tests.pytest;
    };
}
