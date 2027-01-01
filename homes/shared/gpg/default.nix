{
  programs.gpg = {
    enable = true;
    mutableKeys = false;
    mutableTrust = false;
    # scdaemon's own CCID driver claims the YubiKey and hides it from pcscd
    scdaemonSettings.disable-ccid = true;
    publicKeys = [
      {
        source = ./keys.txt;
        trust = "ultimate";
      }
    ];
  };
}
