{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.services.paperless-gdrive;
  paperless = config.services.paperless;
  originals = "${paperless.mediaDir}/documents/originals";
in
{
  options.my.services.paperless-gdrive = {
    enable = lib.mkEnableOption "mirroring the Paperless originals to Google Drive";

    rcloneConfigFile = lib.mkOption {
      type = lib.types.path;
      description = "rclone.conf that defines the `gdrive` remote.";
    };
  };

  # The originals are mirrored to Google Drive so that Drive search finds
  # them. Only the originals go: the archive copies would make every hit
  # appear twice, and their text layer is Tesseract's misreading of
  # photographed Japanese, which Drive would index instead of running its
  # own OCR. The sync mirrors deletions and renames.
  config = lib.mkIf cfg.enable {
    # Paperless creates the originals directory only with its first document,
    # and rclone fails on a missing source.
    systemd.tmpfiles.settings.paperless-gdrive =
      let
        dir = {
          d = {
            inherit (paperless) user group;
            mode = "0750";
          };
        };
      in
      {
        "${paperless.mediaDir}/documents" = dir;
        ${originals} = dir;
      };

    systemd.services.paperless-gdrive = {
      startAt = "hourly";
      serviceConfig = {
        Type = "oneshot";
        User = paperless.user;
        Group = paperless.group;
        LoadCredential = "rclone.conf:${cfg.rcloneConfigFile}";
        RuntimeDirectory = "paperless-gdrive";
      };
      # rclone writes each refreshed access token back into its config, which
      # the read-only credential would refuse. A throwaway copy absorbs it,
      # and the refresh token in sops stays valid.
      script = ''
        install -m 600 "$CREDENTIALS_DIRECTORY/rclone.conf" "$RUNTIME_DIRECTORY/rclone.conf"
        ${lib.getExe pkgs.rclone} sync \
          --config "$RUNTIME_DIRECTORY/rclone.conf" \
          ${originals} gdrive:paperless
      '';
    };
  };
}
