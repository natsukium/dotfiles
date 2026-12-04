"""Tests for sync_vllm_metal, against the pyproject shape plamo-translate pins."""

import pytest
from sync_vllm_metal import metal_tag, rewrite, torch_pins

PYPROJECT = """
[tool.uv]
override-dependencies = [
  "opencv-python; sys_platform == 'never'",
  "torch==2.16.0.dev20261013",
  "torchvision==0.30.0.dev20261013",
  "torchaudio==2.11.0.dev20261013",
]

[tool.uv.sources]
vllm = { url = "https://github.com/vllm-project/vllm/releases/download/v0.33.0rc3/vllm-0.33.0%2Bcpu-cp38-abi3-macosx_11_0_arm64.whl" }
vllm-metal = { url = "https://github.com/vllm-project/vllm-metal/releases/download/v0.35.0/vllm_metal-0.35.0-cp312-cp312-macosx_15_0_arm64.whl" }
torch = { url = "https://download-r2.pytorch.org/whl/nightly/cpu/torch-2.16.0.dev20261013-cp312-cp312-macosx_14_0_arm64.whl" }
torchvision = { url = "https://download-r2.pytorch.org/whl/nightly/cpu/torchvision-0.30.0.dev20261013-py3-none-macosx_14_0_arm64.whl" }
torchaudio = { url = "https://download-r2.pytorch.org/whl/nightly/cpu/torchaudio-2.11.0.dev20261013-py3-none-macosx_14_0_arm64.whl" }
"""

REQUIREMENTS = """\
# Override vLLM's Torch pin for upstream MPS submission improvements:
--extra-index-url https://download.pytorch.org/whl/nightly/cpu
torch==2.17.0.dev20261201
torchvision==0.31.0.dev20261201
torchaudio==2.12.0.dev20261201
"""


def test_metal_tag_is_read_from_the_bumped_wheel_url():
    assert metal_tag(PYPROJECT) == "v0.35.0"


def test_torch_pins_skip_options_and_comments():
    assert torch_pins(REQUIREMENTS) == {
        "torch": "2.17.0.dev20261201",
        "torchvision": "0.31.0.dev20261201",
        "torchaudio": "2.12.0.dev20261201",
    }


def test_rewrite_moves_vllm_core_tag_and_wheel_version():
    out = rewrite(PYPROJECT, "v0.35.0", {})
    assert "vllm/releases/download/v0.35.0/vllm-0.35.0%2Bcpu-cp38-abi3-macosx_11_0_arm64.whl" in out


def test_rewrite_updates_torch_override_and_wheel_url_together():
    out = rewrite(PYPROJECT, "v0.35.0", torch_pins(REQUIREMENTS))
    assert '"torch==2.17.0.dev20261201"' in out
    assert "/torch-2.17.0.dev20261201-cp312-cp312-macosx_14_0_arm64.whl" in out
    assert '"torchvision==0.31.0.dev20261201"' in out
    assert "/torchvision-0.31.0.dev20261201-py3-none-macosx_14_0_arm64.whl" in out
    assert "/torchaudio-2.12.0.dev20261201-py3-none" in out


def test_rewrite_leaves_unrelated_lines_alone():
    out = rewrite(PYPROJECT, "v0.35.0", torch_pins(REQUIREMENTS))
    assert "\"opencv-python; sys_platform == 'never'\"" in out
    assert "vllm_metal-0.35.0-cp312" in out


def test_rewrite_refuses_a_pin_it_cannot_place():
    with pytest.raises(SystemExit):
        rewrite(PYPROJECT, "v0.35.0", {"torchcodec": "1.0.0"})
