"""Read the actual CBinFile link records. All private offsets are for 5.030 only."""

import hashlib
import struct
import sys
from pathlib import Path

ISO = Path("reference/TempleOS.ISO")
OUT = Path("build")
TREE = OUT / "original"
SHA = "5d0fc944e5d89c155c0fc17c148646715bc1db6fa5750c0b913772cfec19ba26"
SECTOR = 2048


def require(test, reason):
    if not test:
        raise ValueError(reason)


def symbols(data):
    require(data[4:8] == b"TOSB", "CBinFile signature")
    pos, length = struct.unpack_from("<QQ", data, 16)
    require(length == len(data), "CBinFile length")
    exports = {}
    while data[pos]:
        kind, value = struct.unpack_from("<BI", data, pos)
        end = data.index(0, pos + 5)
        name = data[pos + 5 : end].decode("ascii")
        pos = end + 1
        if kind == 16:
            require(name not in exports, "duplicate relative export " + name)
            exports[name] = value + 32
        if kind in (20, 21, 22, 23, 24):
            pos += 4 * value + (0 if kind == 20 else 4 if kind <= 22 else 8)
    return exports


def layouts():
    for line in Path("reference/expanded.sha256").read_text().splitlines():
        digest, name = line.split("  ", 1)
        require(hashlib.sha256((TREE / name).read_bytes()).hexdigest() == digest, name)
    modules = [
        ("kernel", "0000Boot/0000Kernel.BIN.C", 0x7C00),
        ("compiler", "Compiler/Compiler.BIN", 0),
    ]
    with (OUT / "layout.zig").open("w") as f:
        for module, name, base in modules:
            data = (TREE / name).read_bytes()
            exports = symbols(data)
            print("pub const " + module + " = struct {", file=f)
            for key, offset in sorted(exports.items()):
                print(f'pub const @"{key}" = 0x{base + offset:x};', file=f)
            print("};", file=f)
            if module == "compiler":
                table = struct.unpack_from("<Q", data, 16)[0]
                h = 2166136261
                for byte in data[table:]:
                    h = ((h ^ byte) * 16777619) & 0xFFFFFFFF
                print(
                    f"pub const table_offset = {table};\npub const size = {len(data)};\npub const table_id = {h};",
                    file=f,
                )
            print(module, len(exports), "relative exports")


def pack():
    b = bytearray(ISO.read_bytes())
    require(hashlib.sha256(b).hexdigest() == SHA, "wrong ISO")
    require(
        b[20 * SECTOR + 32 : 20 * SECTOR + 44]
        == bytes.fromhex("880000000000040015000000"),
        "El Torito",
    )
    for filename, start, cap in [
        ("boot32", SECTOR, 4096),
        ("kernel64", SECTOR + 4096, 13 * SECTOR),
    ]:
        raw = (OUT / (filename + ".bin")).read_bytes()
        require(
            0 < len(raw) <= cap and not any(b[start : start + cap]), filename + " slot"
        )
        b[start : start + len(raw)] = raw
        print(filename, len(raw), "bytes")
    loader = (OUT / "dvd.bin").read_bytes()
    require(len(loader) == SECTOR, "loader length")
    b[21 * SECTOR : 22 * SECTOR] = loader
    path = OUT / "TempleOS-Zig-partial.iso"
    path.write_bytes(b)
    print(hashlib.sha256(b).hexdigest(), path)


if __name__ == "__main__":
    {"layout": layouts, "pack": pack}[sys.argv[1]]()
