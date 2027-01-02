{
  config,
  pkgs,
  ...
}:
{
  imports = [
    ../../../systems/shared/hercules-ci/agent.nix
    ../../../systems/nixos/common.nix
    ../../../systems/nixos/desktop.nix
    ../../../systems/nixos/services/hydra
    ../../../systems/nixos/services/llm
    ./hardware-configuration.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";

  my.profiles.base.enable = true;
  my.profiles.desktop.enable = true;
  my.profiles.development.enable = true;

  my.home.enable = true;
  home-manager.users.${config.my.username} = {
    imports = [
      ../../../homes/nixos/desktop.nix
    ];

    my.programs.calibre.enable = true;

    my.services.deepseek-harness = {
      enable = true;
      publicUrl = "https://dsh.home.natsukium.com/";
    };
  };

  inherit
    (pkgs.callPackage ./disko-config.nix {
      disks = [ "/dev/disk/by-id/nvme-MS950G75PCIe4_2048G_30107347368" ];
    })
    disko
    ;

  ext.security.secureboot.enable = true;

  boot = {
    loader = {
      efi.canTouchEfiVariables = true;
    };
    kernelPackages = pkgs.linuxPackages_xanmod_latest;

    # it is required to run `nixos-rebuild switch --target ${aarch64-linux machines}`
    binfmt.emulatedSystems = [ "aarch64-linux" ];
  };

  # 64 GiB RAM but no swap, so parallel Nix C++ builds spike memory and the
  # kernel OOM killer culls desktop apps. Compressed zram gives a reclaim buffer.
  zramSwap.enable = true;

  networking = {
    hostName = "kilimanjaro";
    # Wake-on-LAN also needs a BIOS setting:
    # Advanced > APM Configuration > Power On By PCI-E > Enabled
    interfaces.enp5s0.wakeOnLan.enable = true;
    wireless = {
      enable = true;
      secretsFile = config.sops.secrets.wifi.path;
      networks."82128927-5G".pskRaw = "ext:home";
    };
  };

  fileSystems."/persistent".neededForBoot = true;

  fileSystems."/data" = {
    device = "/dev/disk/by-uuid/4EBE31C2BE31A37F";
    fsType = "ntfs-3g";
    options = [ "rw" ];
  };

  services.syncthing = {
    enable = true;
    openDefaultPorts = true;
    key = config.sops.secrets.syncthing-key.path;
    cert = config.sops.secrets.syncthing-cert.path;
    settings = {
      devices.manyara.id = "QR5JSZF-GGDDSEQ-5LEDB4S-RGLWILH-OYVRYII-GUCDB3V-W3TNVAX-QTCZEAB";
      folders.calibre-library = {
        path = "/data/calibre-library";
        devices = [ "manyara" ];
      };
    };
  };

  sops.secrets.syncthing-key = {
    sopsFile = ./syncthing.yaml;
    owner = config.services.syncthing.user;
  };
  sops.secrets.syncthing-cert = {
    sopsFile = ./syncthing.yaml;
    owner = config.services.syncthing.user;
  };

  sops.secrets.wifi = { };

  my.services.forgejo-runner = {
    enable = true;
    tokenFile = config.sops.secrets.forgejo-runner-token.path;
    uuid = "69badf58-c9e8-4a3d-8a4c-f63bb9e03a60";
    runnerTokenFile = config.sops.secrets.forgejo-runner-connection-token.path;
    windows.enable = true;
  };
  sops.secrets.forgejo-runner-token.sopsFile = ./secrets.yaml;
  sops.secrets.forgejo-runner-connection-token.sopsFile = ./secrets.yaml;

  my.services.windows-vm = {
    enable = true;
    installerIso = "/data/Win11_25H2_English_x64.iso";
    sharedDirectories = [ "/data" ];
  };

  nix.settings = {
    max-jobs = 4;
  };

  my.devices.nvidia.enable = true;

  nixpkgs.config.cudaSupport = true;

  hardware.nvidia-container-toolkit.enable = true;

  programs.steam = {
    enable = true;
    remotePlay.openFirewall = true;
    dedicatedServer.openFirewall = true;
  };

  dualboot.enable = true;

  programs.nix-ld.enable = true;

  my.devices.audio.at2040.enable = true;

  # Full-speed devices behind the LG monitor's KVM hubs fail to enumerate about
  # two seconds after the hubs attach, which matches the autosuspend delay.
  # Once that happens this xHCI refuses every later full-speed device until it
  # is rebound, so the hubs are kept awake.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="05e3", ATTR{idProduct}=="0608", TEST=="power/control", ATTR{power/control}="on"
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="043e", ATTR{idProduct}=="9c04", TEST=="power/control", ATTR{power/control}="on"
  '';

  services.pipewire.wireplumber.extraConfig = {
    "51-alsa-default" = {
      "monitor.alsa.rules" = [
        {
          matches = [
            {
              "node.name" = "alsa_output.pci-0000_01_00.1.hdmi-stereo";
            }
          ];
          actions = {
            update-props = {
              "priority.driver" = 1000;
              "priority.session" = 1000;
            };
          };
        }
      ];
    };
    "99-ephemeral" = {
      "wireplumber.settings" = {
        "node.restore-default-targets" = false;
      };
    };
  };
}
