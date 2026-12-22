"""Prepare a checksum-pinned Linux guest kernel without rebuilding a toolchain."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import subprocess
import urllib.request


URL = "https://dl-cdn.alpinelinux.org/alpine/v3.23/releases/riscv64/alpine-standard-3.23.3-riscv64.iso"
ISO_SHA256 = "3944efd920cdfb34d7f0b03b766ee549c6a82bac582315cfee55993490f2455f"
KERNEL_SHA256 = "c24db98813fb34a0585b538994f6e360bbc757065f0edc50da968ffa04a79879"
CONFIG_SHA256 = "b4e6559d6138a0bb25cb4784e30636d3fba3e4c01cd513b64f721f735b9df1cf"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--iso", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--tar", default="bsdtar")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    iso = args.iso or args.output / "alpine.iso"
    if args.iso is None:
        with urllib.request.urlopen(URL, timeout=120) as response, iso.open("wb") as target:
            while block := response.read(1024 * 1024):
                target.write(block)
    if sha(iso.read_bytes()) != ISO_SHA256:
        raise RuntimeError("RVV kernel ISO checksum mismatch")
    kernel = subprocess.check_output([args.tar, "-xOf", str(iso), "boot/vmlinuz-lts"], timeout=60)
    config = subprocess.check_output([args.tar, "-xOf", str(iso), "boot/config-6.18.7-0-lts"], timeout=60)
    if sha(kernel) != KERNEL_SHA256 or sha(config) != CONFIG_SHA256:
        raise RuntimeError("RVV kernel/config checksum mismatch")
    for flag in ["CONFIG_RISCV_ISA_V=y", "CONFIG_RISCV_ISA_V_DEFAULT_ENABLE=y",
                 "CONFIG_BLK_DEV_INITRD=y", "CONFIG_PROC_FS=y", "CONFIG_SERIAL_8250_CONSOLE=y"]:
        if flag not in config.decode().splitlines():
            raise RuntimeError("missing guest kernel capability: " + flag)
    image = gzip.decompress(kernel)
    (args.output / "Image").write_bytes(image)
    (args.output / "config").write_bytes(config)
    evidence = {"schema": "zev.rvv-guest-kernel/1", "status": "prepared", "linux": "6.18.7-0-lts",
                "iso_url": URL, "iso_sha256": ISO_SHA256, "compressed_kernel_sha256": KERNEL_SHA256,
                "config_sha256": CONFIG_SHA256, "image_sha256": sha(image), "image_bytes": len(image),
                "scope": "prebuilt kernel preparation only; guest boot, RVV execution and thread permission remain unverified"}
    (args.output / "kernel.json").write_text(json.dumps(evidence, indent=2) + "\n")
    print("Prepared checksum-pinned RVV Linux kernel " + evidence["image_sha256"], flush=True)


if __name__ == "__main__":
    main()
