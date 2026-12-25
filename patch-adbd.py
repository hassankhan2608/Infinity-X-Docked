#!/usr/bin/env python3
"""Re-enable ADB authentication in the GSI's com.android.adbd APEX.

The Infinity-X adbd stores `auth_required = false` at the start of main() and
never reads ro.adb.secure, so any client that reaches port 5555 gets a shell.
The variable's initial value is true; replacing that one store with a NOP
restores it. The payload is edited in place, so the APEX layout and its signed
vbmeta stay unchanged. apexd does not put dm-verity on pre-installed APEXes.

Usage: patch-adbd.py IN.apex OUT.apex
"""
import struct
import sys
import zipfile
import zlib
from pathlib import Path

PAYLOAD = "apex_payload.img"
# adrp x25 / nop / adr x0, "ADB_TRACE..." / strb wzr, [x25, #0x198] / bl getenv
CONTEXT = bytes.fromhex("990b00901f2003d56082ad303f63063966920594")
STORE_OFFSET = 12
NOP = bytes.fromhex("1f2003d5")


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    src, dst = Path(sys.argv[1]), Path(sys.argv[2])
    data = bytearray(src.read_bytes())
    with zipfile.ZipFile(src) as apex:
        info = apex.getinfo(PAYLOAD)
        central = apex.start_dir
    if info.compress_type != zipfile.ZIP_STORED:
        raise SystemExit(f"{src}: {PAYLOAD} is compressed")
    if data.count(CONTEXT) != 1:
        raise SystemExit(f"{src}: expected one auth_required store, found {data.count(CONTEXT)}")
    store = data.index(CONTEXT) + STORE_OFFSET
    data[store:store + 4] = NOP

    local = info.header_offset
    name_len, extra_len = struct.unpack_from("<HH", data, local + 26)
    start = local + 30 + name_len + extra_len
    end = start + info.compress_size
    if not start <= store < end:
        raise SystemExit(f"{src}: auth_required store is outside {PAYLOAD}")
    crc = zlib.crc32(memoryview(data)[start:end])
    entry = central
    while data[entry:entry + 4] == b"PK\x01\x02":
        name_len, extra_len, comment_len = struct.unpack_from("<HHH", data, entry + 28)
        if data[entry + 46:entry + 46 + name_len] == PAYLOAD.encode():
            struct.pack_into("<I", data, entry + 16, crc)
            break
        entry += 46 + name_len + extra_len + comment_len
    # With flag bit 3 the local CRC is zero and a data descriptor follows.
    if info.flag_bits & 0x8:
        field = end + 4 if data[end:end + 4] == b"PK\x07\x08" else end
    else:
        field = local + 14
    struct.pack_into("<I", data, field, crc)
    dst.write_bytes(data)
    with zipfile.ZipFile(dst) as apex:
        if (bad := apex.testzip()) is not None:
            raise SystemExit(f"{dst}: corrupt member {bad}")


if __name__ == "__main__":
    main()
