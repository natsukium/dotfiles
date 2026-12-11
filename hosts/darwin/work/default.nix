{
  config,
  lib,
  pkgs,
  ...
}:
let
  hmCfg = config.home-manager.users.${config.my.username};
in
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
  };

  system.stateVersion = 6;

  services.paperless = {
    enable = true;
    settings = {
      PAPERLESS_OCR_LANGUAGE = "jpn+eng";
      # Files receipts the way they were kept on Drive, from the date, issuer
      # and amount that paperless-gpt fills in. Monetary fields are stored as
      # JPY110000.00.
      PAPERLESS_FILENAME_FORMAT = "{{ created_year }}/{{ created_month }}/{{ created }}_{{ correspondent }}_{{ custom_fields|get_cf_value('金額', '')|replace('JPY', '')|replace('.00', '') }}";
      PAPERLESS_FILENAME_FORMAT_REMOVE_NONE = true;
    };
    # A nightly copy of the originals under the same names, browsable as
    # plain PDFs; archives and thumbnails can be regenerated after an import.
    exporter = {
      enable = true;
      settings = {
        use-filename-format = true;
        no-archive = true;
        no-thumbnail = true;
      };
    };
    # Deriving the list from PAPERLESS_OCR_LANGUAGE would rebuild tesseract,
    # ocrmypdf and paperless-ngx locally instead of fetching them from the cache.
    tesseractLanguages = null;
    passwordFile = config.sops.secrets."paperless/admin-password".path;
  };

  sops.secrets."paperless/admin-password" = {
    sopsFile = ./secrets.yaml;
    owner = config.services.paperless.user;
  };

  # Tesseract still misreads shop names and most of a photographed receipt, so
  # paperless-gpt re-OCRs documents with a vision model. Gemma 4 31B read the
  # most fields correctly of the local models tried. It runs on llama.cpp
  # because nixpkgs builds Ollama without MLX, which Ollama requires for this
  # model. llama-swap starts it on the first request so that further models
  # can be added and served from the same OpenAI-compatible endpoint.
  services.llama-swap = {
    enable = true;
    listenAddress = "0.0.0.0";
    port = 28984;
    settings = {
      models.gemma-4-31b.cmd =
        "${lib.getExe' pkgs.llama-cpp "llama-server"} --port \${PORT} "
        + lib.escapeShellArgs [
          "-hf"
          "ggml-org/gemma-4-31B-it-GGUF:Q8_0"
          "-ngl"
          "999"
          "-c"
          "16384"
          "-np"
          "1"
          # The default batch of 512 caps an image at 512 tokens, which loses
          # detail on a full receipt.
          "-ub"
          "2048"
          "-b"
          "2048"
          "--jinja"
          # Thinking made up four fifths of the generated tokens without
          # improving the transcription.
          "--chat-template-kwargs"
          ''{"enable_thinking":false}''
          "--reasoning-budget"
          "0"
        ];
      # PLaMo stays a launchd agent of its own because its vllm-metal
      # environment lives in home-manager; llama-swap only routes to it.
      peers.plamo = {
        proxy = "http://127.0.0.1:${toString hmCfg.my.services.plamo-translate.port}";
        models = [ "plamo-3-translate-2b" ];
      };
    };
  };

  services.paperless-gpt = {
    enable = true;
    port = 28982;
    environmentFile = config.sops.secrets."paperless-gpt/environment".path;
    settings = {
      PAPERLESS_BASE_URL = "http://127.0.0.1:${toString config.services.paperless.port}";
      LLM_PROVIDER = "openai";
      LLM_MODEL = "gemma-4-31b";
      VISION_LLM_PROVIDER = "openai";
      VISION_LLM_MODEL = "gemma-4-31b";
      OPENAI_BASE_URL = "http://127.0.0.1:${toString config.services.llama-swap.port}/v1";
      # Required by the client but ignored by llama-swap.
      OPENAI_API_KEY = "unused";
      OCR_PROVIDER = "llm";
      # Receipts issued as PDFs already carry exact text.
      OCR_SKIP_DIGITAL_PAGES = "true";
      # No document types are defined; the category is a tag.
      AUTO_GENERATE_DOCUMENT_TYPE = "false";
      # Caps a transcription that falls into repeating itself.
      VISION_LLM_MAX_TOKENS = "1500";
      LLM_LANGUAGE = "Japanese";
    };
    # The default prompt asks to preserve the layout, which made the model pad
    # lines with spaces and, on one receipt, never stop.
    prompts."ocr_prompt.tmpl" = ./paperless-gpt-ocr-prompt.tmpl;
    # The file name already carries the date and amount, so the title only
    # needs to say who issued the receipt. Chains are collapsed to one
    # correspondent so a hotel's receipts are not split across its branches.
    prompts."title_prompt.tmpl" = ./paperless-gpt-title-prompt.tmpl;
    prompts."correspondent_prompt.tmpl" = ./paperless-gpt-correspondent-prompt.tmpl;
  };

  sops.secrets."paperless-gpt/environment" = {
    sopsFile = ./secrets.yaml;
    owner = "_paperless-gpt";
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
}
