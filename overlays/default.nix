# This file is auto-generated from configuration.org.
# Do not edit directly.

{ inputs }:
{
  stable = final: prev: {
  };

  cuda =
    final: prev:
    prev.lib.optionalAttrs (prev.config.cudaSupport or false) (
      let
        pkgsWithCuda = import inputs.nixpkgs-cuda {
          inherit (prev.stdenv.hostPlatform) system;
          config = {
            cudaSupport = true;
            allowUnfree = true;
          };
        };
        pkgs = import inputs.nixpkgs {
          inherit (prev.stdenv.hostPlatform) system;
          config.allowUnfree = true;
        };
      in
      {
        inherit (pkgsWithCuda) ollama;
        inherit (pkgs) onnxruntime;
        handy = prev.handy.override {
          inherit (pkgsWithCuda) onnxruntime;
        };
        calibre = pkgs.calibre;
      }
    );

  temporary-fix = final: prev: {
    vimPlugins =
      let
        testsFail = prev.stdenv.hostPlatform.isDarwin || prev.stdenv.hostPlatform.system == "aarch64-linux";
      in
      prev.vimPlugins
      // prev.lib.optionalAttrs testsFail {
        rustaceanvim = final.neovimUtils.buildNeovimPlugin {
          luaAttr = final.neovim-unwrapped.lua.pkgs.rustaceanvim.overrideAttrs { doCheck = false; };
        };
      };
    haskellPackages = prev.haskellPackages.extend (
      hfinal: hprev: {
        language-docker = final.haskell.lib.compose.doJailbreak hprev.language-docker;
        spdx = final.haskell.lib.compose.doJailbreak hprev.spdx;
      }
    );
    pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
      (pyfinal: pyprev: {
        rubicon-objc = pyprev.rubicon-objc.overridePythonAttrs (old: rec {
          version = "0.5.7";
          src = final.fetchFromGitHub {
            owner = "beeware";
            repo = "rubicon-objc";
            tag = "v${version}";
            hash = "sha256-dsEx9cPkJAgShDne4YbY2yaHQsSS8ljXhX2TpOzfNS4=";
          };
          preCheck = ''
            make darwin
          '';
          disabledTests = (old.disabledTests or [ ]) ++ [ "test_cocoa_lifecycle" ];
        });
        fastmcp =
          if prev.stdenv.hostPlatform.isDarwin then
            pyprev.fastmcp.overridePythonAttrs { doCheck = false; }
          else
            pyprev.fastmcp;
      })
    ];
    handy =
      if prev.stdenv.hostPlatform.isDarwin then
        prev.handy.overrideAttrs (old: {
          checkFlags = (old.checkFlags or [ ]) ++ [
            "--skip=managers::audio::tests::coreaudio_mute_reads_the_same_switch_as_applescript"
          ];
        })
      else
        prev.handy;
    microsoft-gsl =
      if prev.stdenv.hostPlatform.isDarwin then
        prev.microsoft-gsl.overrideAttrs (old: {
          env = old.env // {
            NIX_CFLAGS_COMPILE = "${old.env.NIX_CFLAGS_COMPILE} -Wno-error";
          };
        })
      else
        prev.microsoft-gsl;
    geos =
      if prev.stdenv.hostPlatform.isDarwin then
        prev.geos.overrideAttrs { checkFlags = [ "ARGS=-E unit-geom-Envelope" ]; }
      else
        prev.geos;
  };

  pre-release = final: prev: { };

  patches = final: prev: {
    gh-dash =
      (final.writeShellApplication {
        name = "gh-dash";
        text = ''
          LANG=C.UTF-8 ${final.lib.getExe prev.gh-dash} "$@"
        '';
      }).overrideAttrs
        { pname = "gh-dash"; };
    inherit (final.callPackage ../pkgs/mkShim { }) mkShim commandLineToolsShim;
  };
}
