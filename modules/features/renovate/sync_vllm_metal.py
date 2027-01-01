#!/usr/bin/env python3
"""Bring a uv project's vLLM core and torch pins in line with its vllm-metal.

Renovate bumps only the vllm-metal wheel URL. Each vllm-metal release is built
against one vLLM core release and one torch nightly, and records both in its
tag, so the rest of the pins follow from that tag and only the file needs to be
named. The lock is then regenerated with every transitive dependency upgraded.
"""

import argparse
import json
import re
import subprocess
import sys
import urllib.request
from pathlib import Path

RAW = "https://raw.githubusercontent.com/vllm-project/vllm-metal"
VLLM_RELEASES = "https://api.github.com/repos/vllm-project/vllm/releases/tags"

METAL_TAG = re.compile(r"vllm-project/vllm-metal/releases/download/(?P<tag>v[^/\"]+)/")

VLLM_WHEEL = re.compile(r"https://github\.com/vllm-project/vllm/releases/download/[^\"]+\.whl")

REQUIREMENT = re.compile(r"^(?P<name>[A-Za-z0-9_.-]+)==(?P<version>\S+)$")


def fetch(url: str) -> str:
    with urllib.request.urlopen(url) as response:
        return response.read().decode()


def metal_tag(text: str) -> str:
    match = METAL_TAG.search(text)
    if match is None:
        sys.exit("no vllm-metal release wheel URL found")
    return match["tag"]


def torch_pins(requirements: str) -> dict[str, str]:
    """Exact pins from a pip requirements file, skipping options and comments."""
    pins = {}
    for line in requirements.splitlines():
        match = REQUIREMENT.match(line.strip())
        if match:
            pins[match["name"]] = match["version"]
    return pins


def macos_wheel_url(release: dict) -> str:
    """The macOS arm64 wheel of a vLLM release, whose Python tag varies by release."""
    urls = [
        asset["browser_download_url"]
        for asset in release["assets"]
        if re.search(r"-macosx_\w+_arm64\.whl$", asset["name"])
    ]
    if len(urls) != 1:
        sys.exit(f"expected one macOS arm64 vLLM wheel, found {len(urls)}")
    return urls[0]


def rewrite(text: str, vllm_url: str, pins: dict[str, str]) -> str:
    text, count = VLLM_WHEEL.subn(lambda _: vllm_url, text)
    if count != 1:
        sys.exit(f"expected one vLLM core wheel URL, found {count}")

    for name, version in pins.items():
        text, count = re.subn(rf'"{re.escape(name)}==[^"]+"', f'"{name}=={version}"', text)
        if count != 1:
            sys.exit(f"expected one override for {name}, found {count}")
        # The wheel filename is the only place the URL carries the version.
        text, count = re.subn(rf"(/{re.escape(name)}-)[^-\"]+(-)", rf"\g<1>{version}\g<2>", text)
        if count != 1:
            sys.exit(f"expected one wheel URL for {name}, found {count}")
    return text


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pyproject", type=Path)
    args = parser.parse_args()

    text = args.pyproject.read_text()
    tag = metal_tag(text)
    vllm_tag = fetch(f"{RAW}/{tag}/.github/vllm-release-tag.commit").strip()
    vllm_url = macos_wheel_url(json.loads(fetch(f"{VLLM_RELEASES}/{vllm_tag}")))
    pins = torch_pins(fetch(f"{RAW}/{tag}/vllm_metal/requirements-torch.txt"))
    args.pyproject.write_text(rewrite(text, vllm_url, pins))

    subprocess.run(
        ["uv", "lock", "--upgrade", "--directory", str(args.pyproject.parent)],
        check=True,
    )


if __name__ == "__main__":
    main()
