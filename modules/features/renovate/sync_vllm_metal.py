#!/usr/bin/env python3
"""Bring a uv project's vLLM core and torch pins in line with its vllm-metal.

Renovate bumps only the vllm-metal wheel URL. Each vllm-metal release is built
against one vLLM core release and one torch nightly, and records both in its
tag, so the rest of the pins follow from that tag and only the file needs to be
named. The lock is then regenerated with every transitive dependency upgraded.
"""

import argparse
import re
import subprocess
import sys
import urllib.request
from pathlib import Path

RAW = "https://raw.githubusercontent.com/vllm-project/vllm-metal"

METAL_TAG = re.compile(r"vllm-project/vllm-metal/releases/download/(?P<tag>v[^/\"]+)/")

VLLM_WHEEL = re.compile(
    r"(?P<prefix>vllm-project/vllm/releases/download/)[^/\"]+/vllm-[^%\"]+(?P<suffix>%2B)"
)

REQUIREMENT = re.compile(r"^(?P<name>[A-Za-z0-9_.-]+)==(?P<version>\S+)$")


def fetch(tag: str, path: str) -> str:
    with urllib.request.urlopen(f"{RAW}/{tag}/{path}") as response:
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


def rewrite(text: str, vllm_tag: str, pins: dict[str, str]) -> str:
    vllm_version = vllm_tag.removeprefix("v")
    text, count = VLLM_WHEEL.subn(
        lambda m: f"{m['prefix']}{vllm_tag}/vllm-{vllm_version}{m['suffix']}", text
    )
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
    vllm_tag = fetch(tag, ".github/vllm-release-tag.commit").strip()
    pins = torch_pins(fetch(tag, "vllm_metal/requirements-torch.txt"))
    args.pyproject.write_text(rewrite(text, vllm_tag, pins))

    subprocess.run(
        ["uv", "lock", "--upgrade", "--directory", str(args.pyproject.parent)],
        check=True,
    )


if __name__ == "__main__":
    main()
