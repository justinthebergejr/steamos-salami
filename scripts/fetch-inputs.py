#!/usr/bin/env python3
"""Fetch pinned host build inputs without changing existing checkouts."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import urllib.request


def checkout(path, repo):
    if path.exists():
        head = subprocess.check_output(["git", "-C", path, "rev-parse", "HEAD"], text=True).strip()
        if head != repo["commit"]:
            raise SystemExit(f"{path} has a different HEAD")
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as staging:
        source = Path(staging) / "source"
        subprocess.run(["git", "init", "-q", source], check=True)
        for args in (["remote", "add", "origin", repo["url"]],
                     ["fetch", "--depth=1", "origin", repo["commit"]],
                     ["checkout", "--detach", repo["commit"]]):
            subprocess.run(["git", "-C", source, *args], check=True)
        source.rename(path)


def fetch_verified(path, url, digest):
    if path.exists():
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                raise SystemExit(f"Existing input has a different checksum: {path}")
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as staging:
        download = Path(staging) / "download"
        with urllib.request.urlopen(url, timeout=60) as response, download.open("wb") as output:
            shutil.copyfileobj(response, output)
        with download.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                raise SystemExit(f"Checksum mismatch for {url}")
        os.rename(download, path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("track", choices=["downstream", "mainline"])
    parser.add_argument("kernel_parent", type=Path)
    args = parser.parse_args()
    project = Path(__file__).resolve().parent.parent
    refs = project / "references"
    lock = json.loads((project / "sources.lock").read_text())
    repos = {repo["name"]: repo for repo in lock["repositories"]}
    checkout(refs / "aosp-mkbootimg", repos["aosp-mkbootimg"])
    if args.track == "mainline":
        checkout(refs / "native-salami", repos["native-salami"])
        checkout(args.kernel_parent / "mainline", repos["mainline"])
        return
    for name in ("sm8550", "sm8550-modules", "sm8550-devicetrees"):
        checkout(args.kernel_parent / name, repos[name])
    release = lock["lineage_release"]
    for line in (project / release["image_hashes"]).read_text().splitlines():
        digest, name = line.split()
        fetch_verified(refs / "lineage-release" / name, release["base_url"] + name, digest)
    fetch_verified(refs / "salami-20261204-build-manifest.xml",
                   release["base_url"] + "build-manifest.xml", release["manifest_sha256"])


if __name__ == "__main__":
    main()
