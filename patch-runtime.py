#!/usr/bin/env python3
"""Patch Android 17 LoadKernelConfigs() to succeed with no /proc/config.gz.

This is the upstream Redroid fix for systems whose host kernel lacks
IKCONFIG_PROC: the kernel config is optional, and MemInfoReader.isVmapStack()
must not abort. The patched binaries are copied over the signed GSI in the
container overlay.

Usage: patch-runtime.py PATH
"""
import struct
import sys
from pathlib import Path

# ELF virtual address, original instruction bytes, replacement instruction.
PATCHES = {
    "libvintf.so": (0x8DED4, bytes.fromhex("f603154b"), bytes.fromhex("16008052")),
    "libandroid_runtime.so": (0x1530B8, bytes.fromhex("f603164b"), bytes.fromhex("16008052")),
}


def patch(path: Path, vaddr: int, old: bytes, new: bytes) -> None:
    data = bytearray(path.read_bytes())
    if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        raise SystemExit(f"{path}: not a 64-bit little-endian ELF")
    if struct.unpack_from("<H", data, 18)[0] != 183:
        raise SystemExit(f"{path}: not an AArch64 ELF")
    phoff = struct.unpack_from("<Q", data, 32)[0]
    phentsize = struct.unpack_from("<H", data, 54)[0]
    phnum = struct.unpack_from("<H", data, 56)[0]
    for i in range(phnum):
        off = phoff + i * phentsize
        typ, _flags, foff, va, _pa, filesz, _memsz, _align = struct.unpack_from("<IIQQQQQQ", data, off)
        if typ == 1 and va <= vaddr < va + filesz:
            pos = foff + (vaddr - va)
            if pos + 4 > len(data) or data[pos:pos + 4] != old:
                raise SystemExit(f"{path}: unexpected instruction at {vaddr:#x}: {data[pos:pos+4].hex()}")
            data[pos:pos + 4] = new
            path.write_bytes(data)
            return
    raise SystemExit(f"{path}: virtual address {vaddr:#x} is not mapped")


if len(sys.argv) != 2:
    raise SystemExit(__doc__)
target = Path(sys.argv[1])
name = target.name
if name not in PATCHES:
    raise SystemExit(f"no patch entry for {name}")
patch(target, *PATCHES[name])
