{
  config,
  lib,
  pkgs,
  ...
}:
let
  hmCfg = config.home-manager.users.${config.my.username};

  # No llama.cpp release supports NemoChonk yet; only the coding models take
  # this build, so Gemma keeps the cached llama-cpp. Drop once a release lands.
  llama-cpp-unstable = pkgs.llama-cpp.overrideAttrs {
    version = "1.2.0-unstable-2026-12-18";
    src = pkgs.fetchFromGitHub {
      owner = "ggml-org";
      repo = "llama.cpp";
      rev = "e922afc6eaafefa3aafe1ef5a806643171b46841";
      hash = "sha256-Anq+MY38LK85m4GODvBt9totUoLRrk6p5OsDhXQ0aMM=";
    };
    npmDepsHash = "sha256-DTRhawes52okfj8z8F5fhrU7KeAOUoxyAcb1xaaRyiw=";
  };

  muse-inference = pkgs.callPackage ./muse-inference.nix { };

  # Glimmer's template has no switch that turns reasoning off: even
  # "Reasoning strength: 0" thinks for hundreds of tokens. Opening the turn on
  # the user channel skips it, and only requests that set skip_reasoning get
  # that, so the coding agents keep reasoning on the same loaded model.
  glimmerTokenizer = pkgs.runCommand "glimmer-1-5-tokenizer" { } ''
    cp -r ${muse-inference}/${pkgs.python3.sitePackages}/muse_inference/tokenizers/glimmer_1_5 $out
    chmod -R u+w $out
    substituteInPlace $out/chat_template.jinja --replace-fail \
      "{{- '<|start|>assistant' -}}" \
      "{{- '<|start|>assistant' -}}{%- if skip_reasoning | default(false) -%}{{- ' to=user<|message|>' -}}{%- endif -%}"
  '';

  museGlimmer = rec {
    repo = "meta-models/Muse-Glimmer-1.5-30B-ExecuTorch";
    rev = "e290bb1556dce9ffc4d90b19ee819ea3b5ad89f9";
    variant = "metal-int4-text-vision";
    path = "${config.services.llama-swap.stateDir}/cache/models--${
      lib.replaceStrings [ "/" ] [ "--" ] repo
    }/snapshots/${rev}/${variant}";
  };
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
      # The coding models below run with --offline. With -hf alone, llama.cpp
      # fetches whatever the repository holds now, and a re-upload turns the
      # next start into a download of tens of gigabytes that llama-swap's
      # two-minute health check kills. Their files are downloaded and copied
      # into llama-swap's cache by hand instead.
      #
      # Mistral 5 Nano, with the 400k context Claude Code works within rather
      # than the model's 1M. Weights and KV cache hold about 62 GB while
      # loaded, so it unloads after ten idle minutes.
      models.mistral-5-nano.ttl = 600;
      models.mistral-5-nano.cmd =
        "${lib.getExe' llama-cpp-unstable "llama-server"} --port \${PORT} "
        + lib.escapeShellArgs [
          "-hf"
          "ggml-org/NemoChonk-Nano-95B-A7B-Preview-GGUF:MXFP4"
          "--offline"
          "--spec-type"
          "draft-mtp"
          "-ngl"
          "999"
          "-c"
          "409600"
          "-np"
          "1"
          "--jinja"
          "--temp"
          "1.0"
          "--top-p"
          "1.0"
          "--min-p"
          "0.005"
        ];
      # Qwen4 35B-A3B: 3B active parameters make it the fastest of the coding
      # models. Q8_0, since memory is not what limits a model this size.
      models.qwen4-35b-a3b.ttl = 600;
      models.qwen4-35b-a3b.cmd =
        "${lib.getExe' llama-cpp-unstable "llama-server"} --port \${PORT} "
        + lib.escapeShellArgs [
          "-hf"
          "ggml-org/Qwen4-35B-A3B-GGUF:Q8_0"
          "--offline"
          "--spec-type"
          "draft-mtp"
          "-ngl"
          "999"
          "-c"
          "409600"
          "-np"
          "1"
          "--jinja"
          "--temp"
          "1.0"
          "--top-p"
          "0.95"
          "--top-k"
          "20"
          "--min-p"
          "0.0"
        ];
      # Muse Glimmer 1.5 runs on Meta's own engine and INT4 export, which
      # decoded twice as fast as llama.cpp on the same weights and drafter.
      # Unloading also drops the prefix cache, which lives only in memory, and a
      # 200k-token session then takes over five minutes to prefill again. Eight
      # hours outlasts a break within the working day.
      models.muse-glimmer-1-5.ttl = 28800;
      models.muse-glimmer-1-5.cmd =
        "${lib.getExe muse-inference} serve --port \${PORT} "
        + lib.escapeShellArgs [
          "--model"
          museGlimmer.path
          "--tokenizer"
          glimmerTokenizer
          "--context"
          "409600"
          "--concurrency"
          "2"
        ];
      models.muse-glimmer-1-5.useModelName = "glimmer_1_5";
      # Transcription and naming need no reasoning, and with it the default
      # xhigh effort spent paperless-gpt's whole 1500-token budget before any
      # text. Without it, Glimmer read as many fields as Gemma 4 31B in at most
      # a third of the time.
      models.muse-glimmer-1-5.filters.setParamsByID."muse-glimmer-1-5:no-think" = {
        chat_template_kwargs.skip_reasoning = true;
      };
      # PLaMo stays a launchd agent of its own because its vllm-metal
      # environment lives in home-manager; llama-swap only routes to it.
      peers.plamo = {
        proxy = "http://127.0.0.1:${toString hmCfg.my.services.plamo-translate.port}";
        models = [ "plamo-3-translate-2b" ];
      };
    };
  };

  # muse-inference pull follows the repository's main branch, so a re-upload
  # would swap the model unnoticed. This fetches the pinned commit once per
  # load instead, and finds it already cached on every later run.
  launchd.daemons.muse-glimmer-download = {
    command = lib.escapeShellArgs [
      (lib.getExe' pkgs.python3Packages.huggingface-hub "hf")
      "download"
      museGlimmer.repo
      "--revision"
      museGlimmer.rev
      "--include"
      "${museGlimmer.variant}/*"
      "--cache-dir"
      "${config.services.llama-swap.stateDir}/cache"
    ];
    serviceConfig = {
      UserName = "_llama-swap";
      GroupName = "_llama-swap";
      EnvironmentVariables.HOME = config.services.llama-swap.stateDir;
      RunAtLoad = true;
      StandardOutPath = "${config.services.llama-swap.stateDir}/muse-glimmer-download.log";
      StandardErrorPath = "${config.services.llama-swap.stateDir}/muse-glimmer-download.log";
    };
  };

  services.paperless-gpt = {
    enable = true;
    port = 28982;
    environmentFile = config.sops.secrets."paperless-gpt/environment".path;
    settings = {
      PAPERLESS_BASE_URL = "http://127.0.0.1:${toString config.services.paperless.port}";
      LLM_PROVIDER = "openai";
      # Sharing the coding agents' model keeps llama-swap from swapping it out
      # for each document.
      LLM_MODEL = "muse-glimmer-1-5:no-think";
      VISION_LLM_PROVIDER = "openai";
      VISION_LLM_MODEL = "muse-glimmer-1-5:no-think";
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
