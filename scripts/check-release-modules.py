#!/usr/bin/env python3
"""Check the modules shipped inside the pinned salami vendor ramdisk."""
import subprocess
import sys
from pathlib import Path


def main():
    modules = Path(sys.argv[1])
    files = {path.name for path in modules.glob("*.ko")}
    expected = "5.15.223-ga3039b28d0a9 SMP preempt mod_unload modversions aarch64"
    for name in sorted(files):
        actual = subprocess.check_output(["modinfo", "-F", "vermagic", modules / name], text=True).strip()
        if actual != expected:
            raise SystemExit(f"Unexpected vermagic for {name}: {actual}")
    deps = {}
    for line in (modules / "modules.dep").read_text().splitlines():
        source, required = line.split(":", 1)
        deps[Path(source).name] = {Path(word).name for word in required.split()}
    if set(deps) != files:
        raise SystemExit("modules.dep and the packaged modules differ")
    roots = {"dwc3-msm.ko", "phy-msm-snps-eusb2.ko", "phy-msm-m31-eusb2.ko", "repeater-qti-pmic-eusb2.ko"}
    pending = list(roots)
    closure = set()
    while pending:
        name = pending.pop()
        if name in closure:
            continue
        if name not in deps:
            raise SystemExit(f"Missing USB module dependency: {name}")
        closure.add(name)
        pending.extend(deps[name] - closure)
    print(f"{len(files)} module vermagic strings match the release kernel. USB dependency closure: {len(closure)} modules.")
    print("USB module names:", " ".join(sorted(closure)))


if __name__ == "__main__":
    main()
