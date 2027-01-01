{
  age-plugin-yubikey,
  makeWrapper,
  runCommand,
  sops,
  symlinkJoin,
}:

let
  # sops encrypts to age1tagpq1 recipients only through a plugin of that name
  tagpq = runCommand "age-plugin-tagpq" { } ''
    mkdir -p $out/bin
    ln -s ${age-plugin-yubikey}/bin/age-plugin-yubikey $out/bin/age-plugin-tagpq
  '';
in
symlinkJoin {
  name = "sops-yubikey-${sops.version}";
  paths = [ sops ];
  nativeBuildInputs = [ makeWrapper ];
  postBuild = ''
    wrapProgram $out/bin/sops \
      --prefix PATH : ${age-plugin-yubikey}/bin:${tagpq}/bin \
      --run 'yubikey=''${XDG_CONFIG_HOME:-$HOME/.config}/sops/age/yubikey.txt' \
      --run 'if [ -z "''${SOPS_AGE_KEY_FILE+x}" ] && [ -f "$yubikey" ]; then export SOPS_AGE_KEY_FILE=$yubikey; fi'
  '';
  inherit (sops) meta;
}
