{
  inputs,
  config,
  lib,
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

  my.services.caddy.cloudflareDns = {
    enable = true;
    environmentFile = config.sops.secrets.caddy-environment.path;
  };

  # HTTPS gives browsers HTTP/2, lifting the six-connection limit that
  # would otherwise cap parallel translation requests.
  services.caddy.virtualHosts."llm.home.natsukium.com".extraConfig = ''
    reverse_proxy work.tail4108.ts.net:28984
  '';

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

  services.paperless = {
    enable = true;
    database.createLocally = true;
    passwordFile = config.sops.secrets."paperless/admin-password".path;
    settings = {
      # services.paperless.domain would hard-code an https URL, but the home
      # vhosts are plain http behind Caddy.
      PAPERLESS_URL = "http://paperless.home.natsukium.com";
      # PAPERLESS_URL alone limits the accepted Host to that name, which
      # answers paperless-gpt's requests to the loopback address with 400.
      PAPERLESS_ALLOWED_HOSTS = "paperless.home.natsukium.com,127.0.0.1,localhost";
      PAPERLESS_OCR_LANGUAGE = "jpn+eng";
    };
    # Deriving the list from PAPERLESS_OCR_LANGUAGE would rebuild tesseract,
    # ocrmypdf and paperless-ngx locally instead of fetching them from the cache.
    tesseractLanguages = null;
    # The export holds the originals and a manifest of the database, which is
    # all document_importer needs to rebuild the instance.
    exporter.enable = true;
  };

  my.services.restic.backups.paperless.paths = [ config.services.paperless.exporter.directory ];

  services.caddy.virtualHosts."http://paperless.home.natsukium.com".extraConfig = ''
    reverse_proxy localhost:${toString config.services.paperless.port}
  '';

  sops.secrets."paperless/admin-password" = {
    sopsFile = ./paperless.yaml;
    owner = config.services.paperless.user;
  };

  # Tesseract misreads much of a photographed Japanese document, so
  # paperless-gpt re-OCRs it with a vision model. manyara has no GPU, so it
  # borrows the work host's Muse Glimmer 1.5 behind llm.home.natsukium.com,
  # the model its coding agents keep loaded, so llama-swap does not swap it
  # out for each document. OCR waits while that host is asleep.
  services.paperless-gpt = {
    enable = true;
    port = 28982;
    settings = {
      PAPERLESS_BASE_URL = "http://127.0.0.1:${toString config.services.paperless.port}";
      PAPERLESS_PUBLIC_URL = config.services.paperless.settings.PAPERLESS_URL;
      LLM_PROVIDER = "openai";
      LLM_MODEL = "muse-glimmer-1-5:no-think";
      VISION_LLM_PROVIDER = "openai";
      VISION_LLM_MODEL = "muse-glimmer-1-5:no-think";
      OPENAI_BASE_URL = "https://llm.home.natsukium.com/v1";
      # Required by the client but ignored by llama-swap.
      OPENAI_API_KEY = "unused";
      OCR_PROVIDER = "llm";
      OCR_SKIP_DIGITAL_PAGES = "true";
      # Caps a transcription that falls into repeating itself.
      VISION_LLM_MAX_TOKENS = "1500";
      LLM_LANGUAGE = "Japanese";
      # While the work host sleeps every request fails at once, and the
      # default of three attempts would fail-tag a document within minutes
      # instead of leaving it for the night.
      OCR_MAX_RETRIES = "0";
      AUTO_TAG_MAX_RETRIES = "0";
    };
    # The default prompt asks to preserve the layout, which made the model pad
    # lines with spaces on the work host.
    prompts."ocr_prompt.tmpl" = ./paperless-gpt-ocr-prompt.tmpl;
  };

  # A token issued from the declared admin account keeps the Paperless
  # credential out of sops; drf_create_token returns the existing token on
  # every later start.
  systemd.services.paperless-gpt = {
    wants = [ "paperless-web.service" ];
    after = [ "paperless-web.service" ];
    serviceConfig = {
      RuntimeDirectory = "paperless-gpt";
      ExecStartPre = [
        "+${pkgs.writeShellScript "paperless-gpt-token" ''
          set -euo pipefail
          token=$(${lib.getExe config.services.paperless.manage} drf_create_token admin \
            | ${lib.getExe pkgs.gnused} -n 's/^Generated token \([0-9a-f]*\) for user .*/\1/p')
          [[ -n $token ]]
          umask 077
          printf 'PAPERLESS_API_TOKEN=%s\n' "$token" > /run/paperless-gpt/token.env
        ''}"
        # paperless-gpt only touches documents carrying its trigger tags.
        # Matching every document makes Paperless attach both on
        # consumption, and only then, so a processed document is not picked
        # up again. paperless-gpt holds the metadata step until OCR is done.
        "+${pkgs.writeShellScript "paperless-gpt-trigger-tags" ''
          exec ${lib.getExe config.services.paperless.manage} shell --command ${lib.escapeShellArg ''
            from documents.models import MatchingModel, Tag
            for name in ("paperless-gpt-ocr-auto", "paperless-gpt-auto"):
                Tag.objects.update_or_create(name=name, defaults={"match": ".*", "matching_algorithm": MatchingModel.MATCH_REGEX})
          ''}
        ''}"
      ];
      # systemd reads the file before each command, so it must be allowed to
      # be missing for the ExecStartPre lines that run before it is written.
      EnvironmentFile = [ "-/run/paperless-gpt/token.env" ];
    };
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
