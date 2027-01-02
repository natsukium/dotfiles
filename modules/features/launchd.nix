{ ... }:
{
  flake.modules.homeManager.launchd =
    { config, lib, ... }:
    {
      options.my.launchd.path = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        description = ''
          PATH for launchd agents that run my own tools. launchd starts agents
          with the system PATH alone, which lacks every Nix profile.
        '';
      };

      # launchd does not expand variables, which home.sessionPath may contain.
      config.my.launchd.path = lib.replaceStrings [ "$HOME" ] [ config.home.homeDirectory ] (
        lib.concatStringsSep ":" (
          config.home.sessionPath
          ++ [
            "${config.home.profileDirectory}/bin"
            "/run/current-system/sw/bin"
            "/nix/var/nix/profiles/default/bin"
            "/usr/bin"
            "/bin"
            "/usr/sbin"
            "/sbin"
          ]
        )
      );
    };
}
