#!/usr/bin/env python3
"""Print the extents of logical partitions from the head of an Android super partition.

Usage: lp-extents.py SUPER_HEAD_BIN [NAME...]
Reads LP metadata (geometry at 4096, primary metadata slot 0 at 12288).
Output: name, then 'start_sector count_sectors' (512-byte sectors in super) per extent.
"""
import struct, sys

data = open(sys.argv[1], "rb").read()
names = set(sys.argv[2:])
geo_magic, = struct.unpack_from("<I", data, 4096)
assert geo_magic == 0x616C4467, "bad LP geometry magic"
meta_max, = struct.unpack_from("<I", data, 4096 + 40)
slot = int(__import__("os").environ.get("LP_SLOT", "0"))
off = 4096 + 4096 * 2 + slot * meta_max  # reserved + geometry + backup geometry
magic, major, minor, hsize = struct.unpack_from("<IHHI", data, off)
assert magic == 0x414C5030, "bad LP metadata magic"
tables = off + hsize
desc = struct.unpack_from("<12I", data, off + 12 + 32 + 4 + 32)
(p_off, p_n, p_sz, e_off, e_n, e_sz, *_rest) = desc
for i in range(p_n):
    b = tables + p_off + i * p_sz
    name = data[b:b + 36].split(b"\0")[0].decode()
    _attr, first, count, _grp = struct.unpack_from("<4I", data, b + 36)
    if names and name not in names:
        continue
    ext = []
    for j in range(first, first + count):
        eb = tables + e_off + j * e_sz
        nsec, ttype, tdata, _src = struct.unpack_from("<QIQI", data, eb)
        ext.append(f"{tdata} {nsec}" if ttype == 0 else f"zero {nsec}")
    print(name, *ext, sep="\n  ") if ext else print(name, "(empty)")
