# Shared Home Manager layer for the darwin desktops (katavi, work). The Home
# Manager scaffolding and the base home config come from the home-manager
# module (my.home.enable); each darwin host imports this file into its user's
# home config.
{ pkgs, ... }:
{
  home.packages = with pkgs; [
    # without this, the older builtin `less` would be used
    less
  ];
}
