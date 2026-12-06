{
  lib,
  buildGoModule,
  buildNpmPackage,
  fetchFromGitHub,
}:
let
  # renovate: datasource=github-releases depName=icereed/paperless-gpt extractVersion=^v(?<version>.+)$
  version = "0.31.0";

  src = fetchFromGitHub {
    owner = "icereed";
    repo = "paperless-gpt";
    tag = "v${version}";
    hash = "sha256-h4zpHWSpSBzPj6M9ORtx1w68F/ajORSyIUddnAXaQl0=";
  };

  webApp = buildNpmPackage {
    pname = "paperless-gpt-web";
    inherit version src;
    sourceRoot = "${src.name}/web-app";
    # @swc/core 1.16.13 unpacks its native addon into a cache whose every
    # parent must be owned by the build user or root. The Linux sandbox root
    # belongs to the overflow uid, so vite fails with a bare "Failed to load
    # native binding". 1.16.17 added an opt-out; drop the patch once upstream
    # locks a newer @swc/core.
    patches = [ ./paperless-gpt-swc-core.patch ];
    env.SWC_NATIVE_BINDING_CACHE_SKIP_SECURITY_CHECK = "1";
    npmDepsHash = "sha256-z1/2NsPaThEzfqtpE3KJ69U5j/n9hTKCFrHicgJdZzg=";
    # cpu-features, pulled in by the e2e test tooling, fails to compile and is
    # not needed to build the bundle.
    npmFlags = [ "--ignore-scripts" ];
    installPhase = ''
      cp -r dist $out
    '';
  };
in
buildGoModule {
  pname = "paperless-gpt";
  inherit version src;

  vendorHash = "sha256-PAGZjn8xOsEVNi+JbdgILmDLo1GjK4bBbri/gDKGEh0=";

  preBuild = ''
    cp -r ${webApp} web-app/dist
    substituteInPlace version.go \
      --replace-fail devVersion ${version}
  '';

  # The tests talk to mock HTTP servers and a local Ollama.
  doCheck = false;

  # The binary reads default_prompts/ relative to its working directory.
  postInstall = ''
    mkdir -p $out/share/paperless-gpt
    cp -r default_prompts $out/share/paperless-gpt/
  '';

  # Exposed so nix-update can recompute the npm dependency hash on its own.
  passthru.webApp = webApp;

  meta = {
    description = "Use LLMs and vision models to OCR and tag Paperless-ngx documents";
    homepage = "https://github.com/icereed/paperless-gpt";
    license = lib.licenses.mit;
    mainProgram = "paperless-gpt";
  };
}
