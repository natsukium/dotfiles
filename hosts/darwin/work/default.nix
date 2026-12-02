{ config, pkgs, ... }:
{
  imports = [
    ../../../systems/darwin/common.nix
    ../../../systems/darwin/desktop.nix
    ../../../systems/darwin/linux-builder.nix
  ];

  nixpkgs.hostPlatform = "aarch64-darwin";

  my.profiles.base.enable = true;
  my.profiles.desktop.enable = true;
  my.profiles.development.enable = true;

  my.home.enable = true;
  home-manager.users.${config.my.username} = {
    imports = [
      ../../../homes/darwin/common.nix
      ../../../homes/darwin/desktop.nix
      ./accounts.nix
      ./claude-code.nix
      ./git.nix
      ./pi-coding-agent.nix
    ];

    home.packages = with pkgs; [
      brewCasks.slack
      google-chrome
      google-cloud-sdk
      meetingbar
    ];

    my.services.plamo-translate = {
      enable = true;
      host = "0.0.0.0";
    };

    services.colima.profiles.default = {
      # Docker Desktop is installed on the work machine
      isActive = false;
      settings = {
        disk = 200;
        kubernetes.enabled = true;
      };
    };
  };

  system.stateVersion = 6;

  services.paperless = {
    enable = true;
    settings.PAPERLESS_OCR_LANGUAGE = "jpn+eng";
    # Deriving the list from PAPERLESS_OCR_LANGUAGE would rebuild tesseract,
    # ocrmypdf and paperless-ngx locally instead of fetching them from the cache.
    tesseractLanguages = null;
    passwordFile = config.sops.secrets."paperless/admin-password".path;
  };

  sops.secrets."paperless/admin-password" = {
    sopsFile = ./secrets.yaml;
    owner = config.services.paperless.user;
  };

  my.services.timemachine.enableLocalSnapshot = true;

  nix.settings = {
    substituters = [ "https://attmcojp.cachix.org" ];
    trusted-public-keys = [ "attmcojp.cachix.org-1:oru6oV4EttotACGO/YDhmsEyPlPSytG6zWUgTRH3BMQ=" ];
  };

  networking = {
    hostName = "work";
    knownNetworkServices = [
      "USB 10/100/1G/2.5G LAN"
      "Wi-Fi"
    ];
  };

  programs = {
    _1password.enable = true; # Integration with the 1Password GUI
    _1password-gui.enable = true;
  };

  services.ollama = {
    enable = true;
    host = "0.0.0.0";
    loadModels = [
      "gemma4:31b"
      "gemma4:e4b"
      "nemotron-3-super:120b"
      "nemotron3:33b"
      "qwen3.6:27b"
      "qwen3.6:35b"
    ];
  };
}
