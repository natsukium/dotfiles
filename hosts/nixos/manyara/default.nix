{
  inputs,
  config,
  pkgs,
  ...
}:
{
  imports = [
    ../../../systems/nixos/common.nix
    ../../../systems/nixos/services/adguardhome
    ../../../systems/nixos/services/atuin
    ../../../systems/nixos/services/calibre-web
    ../../../systems/nixos/services/continuwuity
    ../../../systems/nixos/services/hermes-agent
    ../../../systems/nixos/services/home-assistant
    ../../../systems/nixos/services/miniflux
    ../../../systems/nixos/services/niks3
    ../../../systems/nixos/services/renovate
    ../../../systems/nixos/services/searxng
    ./hardware-configuration.nix
    inputs.simple-wol-manager.nixosModules.default
  ];

  nixpkgs.hostPlatform = "x86_64-linux";

  my.profiles.base.enable = true;
  my.profiles.server.enable = true;

  my.services.grafana.enable = true;
  my.services.mcp-grafana.enable = true;
  my.services.victoriametrics.enable = true;
  my.services.loki.enable = true;
  my.services.tempo.enable = true;
  my.services.alertmanager.enable = true;
  my.services.blackbox.enable = true;
  my.services.postgres-exporter.enable = true;
  my.services.cloudflare-r2-exporter.enable = true;
  my.services.forgejo.enable = true;
  my.services.bookorbit.enable = true;
  my.services.restic.enable = true;

  inherit (pkgs.callPackage ./disko-config.nix { disks = [ "/dev/nvme0n1" ]; }) disko;

  boot = {
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    kernelPackages = pkgs.linuxPackages_xanmod_latest;
  };

  networking = {
    hostName = "manyara";
  };

  environment.systemPackages = [ pkgs.coreutils ];

  services.cloudflared = {
    enable = true;
    certificateFile = config.sops.secrets.cloudflared-tunnel-cert.path;
  };

  my.services.cloudflared-tunnel = {
    enable = true;
    id = "acfc103f-c6b4-4cef-8269-e1985b80e1ac";
    credentialsFile = config.sops.secrets.cloudflared-tunnel.path;
  };

  sops.secrets.cloudflared-tunnel = {
    sopsFile = ./secrets.yaml;
  };

  # *.home.natsukium.com resolves only inside the tailnet, so certificates
  # come from the DNS-01 challenge against Cloudflare instead of HTTP-01.
  services.caddy = {
    package = pkgs.caddy.withPlugins {
      plugins = [ "github.com/caddy-dns/cloudflare@v0.2.4" ];
      hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
    };
    environmentFile = config.sops.secrets.caddy-environment.path;
    # The zone lookup goes to public resolvers because the tailnet resolver
    # manyara uses answers the SOA query under *.home.natsukium.com, which
    # AdGuard Home rewrites, with NOTIMP.
    globalConfig = ''
      cert_issuer acme {
        dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        resolvers 1.1.1.1 1.0.0.1
      }
    '';
    # HTTPS gives browsers HTTP/2, lifting the six-connection limit that
    # would otherwise cap parallel translation requests.
    virtualHosts."llm.home.natsukium.com".extraConfig = ''
      reverse_proxy work.tail4108.ts.net:28984
    '';
  };

  # Holds CLOUDFLARE_API_TOKEN=<token>. The token is user-owned and limited to
  # the natsukium.com zone with Zone Read (caddy-dns/cloudflare looks up the
  # zone ID) and DNS Write (for the _acme-challenge TXT records). To reissue it
  # with the cf CLI (npm package "cf"):
  #
  #   cf auth login
  #   cf zones list --name natsukium.com                    # zone ID
  #   cf user tokens permission-groups list --name 'Zone Read'
  #   cf user tokens permission-groups list --name 'DNS Write'
  #   cf user tokens create --name caddy-acme-home-natsukium-com --policies \
  #     '[{"effect":"allow","resources":{"com.cloudflare.api.account.zone.<zone ID>":"*"},
  #        "permission_groups":[{"id":"<Zone Read ID>"},{"id":"<DNS Write ID>"}]}]'
  #
  # then store the returned .value with
  # sops set hosts/nixos/manyara/secrets.yaml '["caddy-environment"]' '"CLOUDFLARE_API_TOKEN=<value>"'.
  # Account-owned tokens are not an option: the cf OAuth login is refused
  # access to the account token endpoints.
  sops.secrets.caddy-environment = {
    sopsFile = ./secrets.yaml;
  };

  services.simple-wol-manager = {
    enable = true;
    host = "0.0.0.0";
  };

  services.syncthing = {
    enable = true;
    openDefaultPorts = true;
    guiAddress = "0.0.0.0:8384";
    key = config.sops.secrets.syncthing-key.path;
    cert = config.sops.secrets.syncthing-cert.path;
    settings = {
      devices.kilimanjaro.id = "TGY53EL-MT6DGIB-MJA6B4K-XVPA2KA-M3JHXPJ-GXLUOYH-6656M47-65HZPAI";
      # User-level syncthing instances have separate certs from the system-level
      # instances above, so they need distinct device.
      devices.kilimanjaro-user.id = "YOF7OZK-SCMKTNA-T2GY7NV-DO6C2FG-GCXQITS-MVQMDLS-6JRS6OY-B4QLNQU";
      devices.android.id = "4NKRMZU-E6RYTI2-Y5ZA3ER-BX2RGX6-MGBOSRI-ONAZJGU-BSXU6YC-TEU5SAT";
      devices.work.id = "VFX2CF2-EE4SQQH-VGENCDS-WBVHL7S-MO3HHCW-6C35PFY-GN3XJWK-3VOIPQY";
      folders.calibre-library = {
        path = "/data/books";
        devices = [ "kilimanjaro" ];
        # syncthing runs as a different user from the directory owner (calibre-web),
        # so it cannot chown/chmod synced files — permission sync must be disabled
        ignorePerms = true;
      };
      # The org folder is synced into the host, then exposed to the
      # hermes-agent guest via virtiofs (see microvm.vms.hermes-agent below).
      # Running syncthing inside the guest would need another state volume and
      # a second device ID per host; keeping the daemon on the host reuses the
      # existing cert/key and keeps the VM closer to ephemeral.
      folders.org = {
        path = "/var/lib/syncthing/org";
        devices = [
          "kilimanjaro-user"
          "android"
          "work"
        ];
        # Peers send file modes that match their local user (typically 0644
        # without group write); applying those locally would lock hermes-agent
        # out of files it needs to modify. Ignoring incoming perms lets the
        # syncthing UMask=0002 below produce 0664/2775 entries that the
        # org-sync group can write.
        ignorePerms = true;
      };
    };
  };

  # Shared gid pinned on both manyara and the hermes-agent guest so virtiofs's
  # passthrough mode lines up: files created by syncthing (host uid) and
  # hermes-agent (guest uid) end up in the same gid namespace, and group write
  # bits propagate across the host/guest boundary.
  users.groups.org-sync.gid = 9001;
  users.users.${config.services.syncthing.user}.extraGroups = [
    # syncthing needs write access to /data/books which is owned by calibre-web
    config.services.calibre-web.group
    "org-sync"
  ];
  # microvm.nix runs virtiofsd as the `microvm` user; without org-sync
  # membership it cannot traverse a 2770 directory to expose it to the guest.
  users.users.microvm.extraGroups = [ "org-sync" ];

  # syncthing creates the folder lazily; pre-create with the org-sync group +
  # setgid so new entries inherit the shared gid regardless of who creates
  # them (syncthing on host, or hermes via virtiofs).
  systemd.tmpfiles.rules = [
    "d /var/lib/syncthing/org 2770 ${config.services.syncthing.user} org-sync -"
    # setgid (2xxx) ensures new files/dirs inherit the calibre-web group,
    # so both syncthing (group member) and calibre-web (owner) can access them
    "d /data/books 2775 ${config.services.calibre-web.user} ${config.services.calibre-web.group} -"
  ];
  # default umask 0022 strips group write, preventing calibre-web from modifying
  # files syncthing creates — 0002 preserves group write so both services can coexist
  systemd.services.syncthing.serviceConfig.UMask = "0002";

  # hermes sometimes creates files with an explicit 0600 mode (mkstemp-style
  # atomic saves ignore its UMask), which hides them from syncthing's
  # group-based access and silently keeps them out of the sync set. Default
  # ACLs cannot enforce the invariant — an explicit chmod also rewrites the
  # ACL mask — so restore group access periodically instead. The find filter
  # keeps idle runs from touching ctimes, which would churn inotify and
  # trigger needless syncthing rescans.
  systemd.services.org-sync-perms = {
    description = "Restore org-sync group access under the org folder";
    serviceConfig.Type = "oneshot";
    script = ''
      find /var/lib/syncthing/org \
        \( -type f ! -perm -g+rw -o -type d ! -perm -g+rwx \) \
        -exec chmod g+rwX {} +
    '';
  };
  systemd.timers.org-sync-perms = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "5m";
      OnUnitActiveSec = "5m";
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

  networking.firewall.allowedTCPPorts = [ 8384 ];

  sops.secrets.cloudflared-tunnel-cert = { };
}
