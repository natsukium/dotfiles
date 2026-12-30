{
  config,
  lib,
  pkgs,
  ...
}:
let
  tokenFile = config.my.services.paperless.apiTokenFile;
in
{
  options.my.services.paperless.apiTokenFile = lib.mkOption {
    type = lib.types.path;
    readOnly = true;
    default = "/run/paperless-gpt/token.env";
    description = ''
      File in systemd `EnvironmentFile` format that sets `PAPERLESS_API_TOKEN`.
      It exists while paperless-gpt is running.
    '';
  };

  config = lib.mkIf config.my.services.paperless.enable {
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
            printf 'PAPERLESS_API_TOKEN=%s\n' "$token" > ${tokenFile}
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
        EnvironmentFile = [ "-${tokenFile}" ];
      };
    };
  };
}
