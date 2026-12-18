#!/usr/bin/env python3
"""Patch Android 17 LoadKernelConfigs() to succeed with no /proc/config.gz.

This is the Redroid fix for systems whose host kernel lacks IKCONFIG_PROC:
the kernel config is optional, and MemInfoReader.isVmapStack() must not abort.
The patched binaries are copied over the signed GSI in the container overlay.
"""
import struct
import sys

# ELF virtual address, original instruction bytes, replacement instruction.
PATCHES = {
    "libvintf.so": (0x8DED4, bytes.fromhex("f603154b"), bytes.fromhex("16008052")),
    "libandroid_runtime.so": (0x1530B8, bytes.fromhex("f603164b"), bytes.fromhex("16008052")),
}


def patch(path: str, vaddr: int, old: bytes, new: bytes) -> None:
    data = bytearray(open(path, "rb").read())
    if data[:4] != b"\x7fELF" or data[4] != 2:
        raise SystemExit(f"{path}: not a 64-bit little-endian ELF")
    phoff = struct.unpack_from("<Q", data, 32)[0]
    phentsize = struct.unpack_from("<H", data, 54)[0]
    phnum = struct.unpack_from("<H", data, 56)[0]
    for i in range(phnum):
        off = phoff + i * phentsize
        typ, _flags, foff, va, _pa, filesz, _memsz, _align = struct.unpack_from("<IIQQQQQQ", data, off)
        if typ == 1 and va <= vaddr < va + filesz:
            pos = foff + (vaddr - va)
            if data[pos:pos + 4] != old:
                raise SystemExit(f"{path}: unexpected instruction at {vaddr:#x}: {data[pos:pos+4].hex()}")
            data[pos:pos + 4] = new
            open(path, "wb").write(data)
            return
    raise SystemExit(f"{path}: virtual address {vaddr:#x} is not mapped")


path = sys.argv[1]
name = path.rsplit("/", 1)[-1]
if name not in PATCHES:
    raise SystemExit(f"no patch entry for {name}")
patch(path, *PATCHES[name])
