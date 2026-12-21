{
  lib,
  python3Packages,
  fetchurl,
}:
python3Packages.buildPythonApplication rec {
  pname = "muse-inference";
  # renovate: datasource=pypi depName=muse-inference
  version = "0.1.0rc7";
  format = "wheel";

  # The wheel bundles the prebuilt ExecuTorch worker and its Metal library;
  # building them from source needs the Xcode Metal toolchain.
  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/py3/m/muse-inference/muse_inference-${version}-py3-none-macosx_26_0_arm64.whl";
    hash = "sha256-vxah6bt536iQzT5qNzLHl0+ZrWD0vS7kTkxXqHEnHsU=";
  };

  dependencies = with python3Packages; [
    fastapi
    httpx
    huggingface-hub
    jinja2
    jsonschema
    platformdirs
    pydantic
    pyyaml
    regex
    transformers
    uvicorn
  ];

  # Only the tokenizer is taken from transformers.
  pythonRelaxDeps = [ "transformers" ];

  # Stripping would invalidate the worker's signature, and macOS refuses to
  # run an unsigned arm64 binary.
  dontStrip = true;

  pythonImportsCheck = [ "muse_inference" ];

  meta = {
    description = "Inference engine for Meta's Muse models";
    homepage = "https://github.com/meta-models/muse-inference";
    license = lib.licenses.asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "aarch64-darwin" ];
    mainProgram = "muse-inference";
  };
}
