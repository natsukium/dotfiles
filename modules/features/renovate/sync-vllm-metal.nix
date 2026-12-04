{
  git,
  lib,
  makeBinaryWrapper,
  python3,
  python312,
  runCommandLocal,
  uv,
}:
runCommandLocal "sync-vllm-metal"
  {
    nativeBuildInputs = [
      makeBinaryWrapper
      python3
    ];

    passthru.tests.pytest =
      runCommandLocal "sync-vllm-metal-tests"
        {
          nativeBuildInputs = [ (python3.withPackages (ps: [ ps.pytest ])) ];
        }
        ''
          cp ${./sync_vllm_metal.py} sync_vllm_metal.py
          cp ${./test_sync_vllm_metal.py} test_sync_vllm_metal.py
          pytest -q
          touch $out
        '';

    meta.mainProgram = "sync-vllm-metal";
  }
  ''
    install -Dm755 ${./sync_vllm_metal.py} $out/bin/sync-vllm-metal
    patchShebangs $out/bin
    # uv builds the git-pinned mlx-lm and mlx-vlm to read their metadata, and a
    # Python it downloads itself would not run on NixOS. vllm-metal ships cp312
    # wheels, hence 3.12.
    wrapProgram $out/bin/sync-vllm-metal \
      --prefix PATH : ${
        lib.makeBinPath [
          git
          python312
          uv
        ]
      } \
      --set UV_PYTHON_DOWNLOADS never
  ''
