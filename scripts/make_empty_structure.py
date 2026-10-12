#!/usr/bin/env python3
"""Writes an empty structure template (GameTest arena) as gzipped NBT.

Usage: make_empty_structure.py <out.nbt> <size x> <size y> <size z>
Tests build their scene inside it with GameTestHelper.setBlock.
"""
import gzip
import struct
import sys

DATA_VERSION = 3465  # Minecraft 1.20.1

TAG_END, TAG_INT, TAG_LIST, TAG_COMPOUND = 0, 3, 9, 10


def name(n):
    b = n.encode()
    return struct.pack(">H", len(b)) + b


def tag_int(n, v):
    return bytes([TAG_INT]) + name(n) + struct.pack(">i", v)


def tag_int_list(n, values):
    return bytes([TAG_LIST]) + name(n) + bytes([TAG_INT]) + struct.pack(">i", len(values)) + b"".join(
        struct.pack(">i", v) for v in values)


def tag_empty_list(n):
    return bytes([TAG_LIST]) + name(n) + bytes([TAG_END]) + struct.pack(">i", 0)


def main():
    out, sx, sy, sz = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
    body = (tag_int("DataVersion", DATA_VERSION) + tag_int_list("size", [sx, sy, sz]) +
            tag_empty_list("palette") + tag_empty_list("blocks") + tag_empty_list("entities"))
    root = bytes([TAG_COMPOUND]) + name("") + body + bytes([TAG_END])
    with gzip.open(out, "wb") as f:
        f.write(root)


main()
