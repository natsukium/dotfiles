{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.paperless-gpt;
in
{
  options.services.paperless-gpt = {
    enable = lib.mkEnableOption "paperless-gpt";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./package.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ./package.nix { }";
      description = "The paperless-gpt package to use.";
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address the web UI listens on. paperless-gpt has no authentication of
        its own and holds a Paperless API token, so keep it on loopback unless
        something in front of it authenticates.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Port the web UI listens on.";
    };

    settings = lib.mkOption {
      type = with lib.types; attrsOf str;
      default = { };
      example = {
        PAPERLESS_BASE_URL = "http://127.0.0.1:28981";
        LLM_PROVIDER = "ollama";
        LLM_MODEL = "gemma4:e4b";
      };
      description = ''
        Environment variables for paperless-gpt; see its README for the list.
        Put secrets such as `PAPERLESS_API_TOKEN` in
        {option}`services.paperless-gpt.environmentFile` instead.
      '';
    };

    environmentFile = lib.mkOption {
      type = with lib.types; nullOr path;
      default = null;
      example = "/run/secrets/paperless-gpt.env";
      description = "File of `KEY=value` lines loaded into the environment, for secrets.";
    };

    prompts = lib.mkOption {
      type = with lib.types; attrsOf path;
      default = { };
      example = lib.literalExpression ''{ "ocr_prompt.tmpl" = ./ocr_prompt.tmpl; }'';
      description = ''
        Prompt templates that replace the defaults, keyed by file name. They
        are copied over the working copies on every start, so edits made in
        the web UI to these prompts do not survive a restart.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.paperless-gpt.settings.LISTEN_INTERFACE = lib.mkDefault "${cfg.address}:${toString cfg.port}";
  };
}
