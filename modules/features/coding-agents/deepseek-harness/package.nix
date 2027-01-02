{
  stdenv,
  deepseek-harness,
  fetchurl,
}:
if stdenv.hostPlatform.isDarwin then
  deepseek-harness.overrideAttrs (
    finalAttrs: old:
    let
      # macOS grants Accessibility and Screen Recording to the helper's
      # signature, which a source build cannot reproduce.
      cuaHelper = fetchurl {
        url = "https://registry.npmjs.org/@deepseek-ai/dsh-cua-macos/-/dsh-cua-macos-${finalAttrs.version}.tgz";
        hash = "sha256-O1J7FNapo98Fy67f7gLE/6DUqcJte+/VKq0A6Gww0kY=";
      };
    in
    {
      # After fixup, because stripping would break the signature.
      postFixup = (old.postFixup or "") + ''
        tar -xzf ${cuaHelper} --strip-components=1 \
          -C $out/libexec/dsh/packages/computer-use/cua-macos \
          package/native/bin package/cua-helper.json

        # A source tree otherwise recompiles the helper inside the store.
        substituteInPlace $out/libexec/dsh/packages/computer-use/cua-macos/lib/index.js \
          --replace-fail "if (await isSourcePackage(spec.packageRoot))" "if (false)"
      '';
      meta = old.meta // {
        platforms = old.meta.platforms ++ [ "aarch64-darwin" ];
      };
    }
  )
else
  deepseek-harness
