{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.services.paperless-contacts;

  user = "natsukium";
  addressBook = "contacts";
  radicaleUrl = "http://127.0.0.1:5232";
  credential = "google-contacts";
  tokenFile = "/run/vdirsyncer-contacts/token.json";

  paperless-contacts = pkgs.writers.writePython3Bin "paperless-contacts" {
    libraries = ps: [
      ps.requests
      ps.vobject
    ];
    flakeIgnore = [
      "E501"
      "E203"
      "W503"
    ];
  } (builtins.readFile ./paperless-contacts.py);

  fromCredential = key: [
    "shell"
    ''${lib.getExe pkgs.jq} -r .${key} "$CREDENTIALS_DIRECTORY/${credential}"''
  ];
in
{
  options.my.services.paperless-contacts = {
    enable = lib.mkEnableOption "turning business cards in Paperless into Google contacts";

    environmentFile = lib.mkOption {
      type = lib.types.path;
      description = "File in systemd `EnvironmentFile` format that sets `PAPERLESS_API_TOKEN`.";
    };

    googleCredentialsFile = lib.mkOption {
      type = lib.types.path;
      description = ''
        JSON file with the `client_id` and `client_secret` of a Google OAuth
        client and the vdirsyncer `token` issued for it.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Only the two jobs below talk to Radicale, so it stays on loopback and
    # takes the user name without a password. Serving other clients needs real
    # authentication first.
    services.radicale = {
      enable = true;
      settings = {
        auth.type = "none";
        storage = {
          filesystem_folder = "/var/lib/radicale/collections";
          # Created on the user's first request, so either job may run first.
          predefined_collections = builtins.toJSON {
            ${addressBook} = {
              "D:displayname" = "Contacts";
              tag = "VADDRESSBOOK";
            };
          };
        };
      };
    };

    # The default prompt never allows for no tag, so the model picked 名刺 for
    # receipts and letters when nothing else fit, and each of those would have
    # become a Google contact.
    services.paperless-gpt.prompts."tag_prompt.tmpl" = ./paperless-gpt-tag-prompt.tmpl;

    my.services.restic.backups.radicale.paths = [
      config.services.radicale.settings.storage.filesystem_folder
    ];

    # A document tagged 名刺 becomes a contact once paperless-gpt is done with
    # it. The contact-uid custom field marks it as registered, because Google
    # may replace the UID and a lookup in Radicale would then register the card
    # twice. Clearing the field registers the card again.
    systemd.services.paperless-contacts = {
      startAt = "*:0/15";
      requires = [ "paperless-gpt.service" ];
      after = [
        "paperless-gpt.service"
        "radicale.service"
      ];
      environment = {
        PAPERLESS_URL = config.services.paperless-gpt.settings.PAPERLESS_BASE_URL;
        PAPERLESS_PUBLIC_URL = config.services.paperless.settings.PAPERLESS_URL;
        ADDRESS_BOOK_URL = "${radicaleUrl}/${user}/${addressBook}";
        ADDRESS_BOOK_USER = user;
        LLM_URL = config.services.paperless-gpt.settings.OPENAI_BASE_URL;
        LLM_MODEL = config.services.paperless-gpt.settings.LLM_MODEL;
      };
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        EnvironmentFile = cfg.environmentFile;
        ExecStart = lib.getExe paperless-contacts;
      };
    };

    services.vdirsyncer = {
      enable = true;
      jobs.contacts = {
        forceDiscover = true;
        timerConfig.OnCalendar = "*:5/15";
        config = {
          pairs.contacts = {
            a = "radicale";
            b = "google";
            collections = [
              [
                "contacts"
                addressBook
                "default"
              ]
            ];
            # Corrections to a misread card are made on the phone.
            conflict_resolution = "b wins";
          };
          storages = {
            radicale = {
              type = "carddav";
              url = "${radicaleUrl}/${user}/";
              username = user;
              password = "unused";
            };
            google = {
              type = "google_contacts";
              token_file = tokenFile;
              "client_id.fetch" = fromCredential "client_id";
              "client_secret.fetch" = fromCredential "client_secret";
            };
          };
        };
      };
    };

    # vdirsyncer writes each refreshed access token back to the token file,
    # which the read-only credential would refuse. The refresh token in sops
    # stays valid.
    systemd.services."vdirsyncer@contacts" = {
      after = [ "radicale.service" ];
      serviceConfig = {
        LoadCredential = "${credential}:${cfg.googleCredentialsFile}";
        RuntimeDirectory = "vdirsyncer-contacts";
        RuntimeDirectoryMode = "0700";
        ExecStartPre = pkgs.writeShellScript "vdirsyncer-contacts-token" ''
          umask 077
          ${lib.getExe pkgs.jq} -e .token "$CREDENTIALS_DIRECTORY/${credential}" > ${tokenFile}
        '';
      };
    };
  };
}
