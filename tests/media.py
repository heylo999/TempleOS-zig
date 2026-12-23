"""Independent RedSea walk and byte checks, without the Zig reader."""

import collections
import csv
import hashlib
import re
import struct
import subprocess
from pathlib import Path

ROOT = Path("build/original")
OUT = Path("build/verification")
REF = Path("reference/TempleOS.ISO")
IMAGE = Path("build/TempleOS-Zig-partial.iso")


def require(ok, where):
    if not ok:
        raise ValueError(where)


def sha(b):
    return hashlib.sha256(b).hexdigest()


def walk(b, cluster, size, prefix=""):
    for n in range(2, size // 64):
        flags, name, start, length, date = struct.unpack_from(
            "<H38sQQQ", b, cluster * 512 + n * 64
        )
        if not flags:
            continue
        name = name.partition(b"\0")[0].decode("ascii")
        path = prefix + name
        if flags & 16:
            require((ROOT / path).is_dir(), path)
            yield from walk(b, start, length, path + "/")
        else:
            yield path, flags, start, length, date


def verify():
    OUT.mkdir(parents=True, exist_ok=True)
    b = REF.read_bytes()
    target = IMAGE.read_bytes()
    require(
        sha(b) == "5d0fc944e5d89c155c0fc17c148646715bc1db6fa5750c0b913772cfec19ba26",
        "reference ISO",
    )
    require(len(b) == len(target) == 17350656, "length")
    for start, end in [(0, 2048), (32768, 21 * 2048 + 0x1BA), (22 * 2048, len(b))]:
        require(b[start:end] == target[start:end], f"changed bytes at {start}..{end}")
    for addr, file in [(2048, "boot32"), (6144, "kernel64"), (43008, "dvd")]:
        data = Path(f"build/{file}.bin").read_bytes()
        require(data == target[addr : addr + len(data)], file)
    for name in ("boot32", "kernel64"):
        asm = subprocess.check_output(["objdump", "-d", f"build/{name}.elf"], text=True)
        require(not re.search(r"%(?:[xyz]mm|mm)\d", asm), "unexpected SIMD")
    manifest = {}
    for line in Path("reference/expanded.sha256").read_text().splitlines():
        h, p = line.split("  ", 1)
        manifest[p] = h
    counts = collections.Counter()
    records = []
    includes = []
    for path, attr, c, n, date in walk(b, 98, 1536):
        raw = b[c * 512 : c * 512 + n]
        require(raw == target[c * 512 : c * 512 + n] and len(raw) == n, path)
        plain = path.removesuffix(".Z") if attr & 1024 else path
        content = (ROOT / plain).read_bytes()
        require(sha(content) == manifest.pop(plain), plain)
        kind = raw[16] if attr & 1024 else 0
        counts[kind] += 1
        records.append(
            [
                path,
                hex(attr),
                c,
                n,
                hex(date),
                kind,
                sha(raw),
                len(content),
                sha(content),
            ]
        )
        if plain.endswith((".HC", ".HH", ".PRJ")):
            source = content.partition(b"\0")[0].decode("latin1")
            for number, line in enumerate(source.split("\n"), 1):
                m = re.match(r'^\s*#include\s+"([^"]+)"', line)
                if m:
                    includes.append([plain, number, m.group(1)])
    require(not manifest and counts == {0: 7, 1: 1, 2: 525, 3: 119}, "archive coverage")
    for name, head, rows in [
        (
            "inventory",
            "path attributes cluster stored_size cdate compression stored_sha256 expanded_size expanded_sha256",
            records,
        ),
        ("includes", "including_file line literal_target", includes),
    ]:
        with (OUT / (name + ".tsv")).open("w", newline="") as f:
            w = csv.writer(f, delimiter="\t", lineterminator="\n")
            w.writerow(head.split())
            w.writerows(rows)
    print(len(records), "unchanged files,", len(includes), "literal include directives")
    print("All RedSea sectors, boot catalog and original loader prefix identical")
    print("Boot image SHA-256", sha(target))


if __name__ == "__main__":
    verify()
