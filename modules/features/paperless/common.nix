{ config, lib, ... }:
let
  cfg = config.my.services.paperless;
  # The coding agents keep this model loaded, so llama-swap does not have to
  # swap it out for each document.
  model = "muse-glimmer-1-5:no-think";
in
{
  options.my.services.paperless = {
    enable = lib.mkEnableOption "Paperless-ngx with documents read by a local vision model";

    llmUrl = lib.mkOption {
      type = lib.types.str;
      example = "http://127.0.0.1:28984/v1";
      description = "OpenAI-compatible endpoint of the llama-swap that serves the model.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.paperless = {
      enable = true;
      passwordFile = config.sops.secrets."paperless/admin-password".path;
      settings = {
        PAPERLESS_OCR_LANGUAGE = "jpn+eng";
        PAPERLESS_FILENAME_FORMAT_REMOVE_NONE = true;
      };
      # Deriving the list from PAPERLESS_OCR_LANGUAGE would rebuild tesseract,
      # ocrmypdf and paperless-ngx locally instead of fetching them from the cache.
      tesseractLanguages = null;
      exporter.enable = true;
    };

    sops.secrets."paperless/admin-password".owner = config.services.paperless.user;

    # Tesseract misreads much of a photographed Japanese document, so
    # paperless-gpt re-OCRs it with a vision model.
    services.paperless-gpt = {
      enable = true;
      port = 28982;
      settings = {
        PAPERLESS_BASE_URL = "http://127.0.0.1:${toString config.services.paperless.port}";
        LLM_PROVIDER = "openai";
        LLM_MODEL = model;
        VISION_LLM_PROVIDER = "openai";
        VISION_LLM_MODEL = model;
        OPENAI_BASE_URL = cfg.llmUrl;
        # Required by the client but ignored by llama-swap.
        OPENAI_API_KEY = "unused";
        OCR_PROVIDER = "llm";
        # Documents issued as PDFs already carry exact text.
        OCR_SKIP_DIGITAL_PAGES = "true";
        # Caps a transcription that falls into repeating itself.
        VISION_LLM_MAX_TOKENS = "1500";
        # Glimmer's engine answers 400 to the 40-megapixel default. It took
        # 15.4 megapixels and refused 17.3.
        IMAGE_MAX_TOTAL_PIXELS = "15000000";
        LLM_LANGUAGE = "Japanese";
      };
      # The default prompt asks to preserve the layout, which made the model pad
      # lines with spaces and, on one receipt, never stop.
      prompts."ocr_prompt.tmpl" = ./paperless-gpt-ocr-prompt.tmpl;
    };
  };
}
