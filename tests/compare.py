"""Measure whole frames, and separately assert exact equality of static areas."""

import hashlib
import json
import os
import re
import struct
import subprocess
import wave
from pathlib import Path

base = Path("build/verification")
names = (
    "boot",
    "desktop",
    "shell",
    "holyc",
    "tone",
    "file",
    "archive",
    "game",
    "move",
    "logic",
    "gate",
)


def check(value, why):
    if not value:
        raise AssertionError(why)


def crop(frame, x, y, w, h):
    return b"".join(
        frame[(i * 640 + x) * 3 : (i * 640 + x + w) * 3] for i in range(y, y + h)
    )


def glyphs(frame, x, y, text):
    # Compare glyph ink against FontStd from the unmodified kernel itself.
    font = Path("build/original/0000Boot/0000Kernel.BIN.C").read_bytes()[0x65E8:0x6DE8]
    for index, ch in enumerate(text.encode("ascii")):
        tile = crop(frame, x + index * 8, y, 8, 8)
        actual = bytes(
            sum(1 << j for j in range(8) if tile[(i * 8 + j) * 3] == 0)
            for i in range(8)
        )
        check(
            actual == font[ch * 8 : ch * 8 + 8],
            f"missing glyph {chr(ch)} in {text!r} at {x + index * 8},{y}",
        )


def sound(directory):
    with wave.open(str(directory / "speaker.wav"), "rb") as f:
        check(
            (f.getframerate(), f.getsampwidth(), f.getnchannels()) == (44100, 2, 2),
            "unexpected WAV format",
        )
        full = f.getnframes()
        data = f.readframes(17640)  # first 400 ms of the explicit 700 ms tone
    left = [a for a, b in struct.iter_unpack("<hh", data)]
    rises = sum(x < 0 <= y for x, y in zip(left, left[1:]))
    check(
        172 <= rises <= 178 and len(left) == 17640,
        "speaker output missing or incorrect",
    )
    return {
        "frames": full,
        "rising_edges_in_400ms": rises,
        "first_400ms_sha256": hashlib.sha256(data).hexdigest(),
    }


def trace():
    log = (base / "port/guest.trace").read_text()
    addresses = {int(pc, 16) for pc in re.findall(r"^0x([a-f0-9]+):", log, re.M)}
    syms = {}
    for line in subprocess.check_output(
        ["nm", "build/kernel64.elf"], text=True
    ).splitlines():
        p, t, name = line.split()
        if name.startswith("zig_") or name in {"choose", "init64", "_start"}:
            syms[name] = int(p, 16)
    seen = sorted(s for s, a in syms.items() if a in addresses)
    check(0x40000 in addresses and 0x41000 in addresses, "Zig bootstrap skipped")
    for sym in (
        "choose",
        "init64",
        "zig_ArcExpandBuf",
        "zig_ArcCompressBuf",
        "zig_RawPutChar",
        "zig_TaskQueIns",
        "zig_ScanCode2Char",
        "zig_Snd",
        "zig_MsUpdate",
        "zig_MsInit",
        "zig_MemPagAlloc",
        "zig_DskCacheAdd",
        "zig_RCache",
        "zig_FileNameChk",
        "zig_IntEntrySet",
        "zig_LoadPass2",
        "zig_PrsPush",
        "zig_MemberFind",
        "zig_OptSetNOP1",
        "zig_ICModr1",
        "zig_ICU8",
    ):
        check(sym in seen, "missing QEMU translation: " + sym)
    return {
        "protected_mode_entry": True,
        "translated": seen,
        "not_seen_separately": sorted(set(syms) - set(seen)),
    }


def verify():
    directories = [base / "reference", base / "port"]
    result = {
        "iso_sha256": hashlib.sha256(
            Path("build/TempleOS-Zig-partial.iso").read_bytes()
        ).hexdigest(),
        "observations": {},
        "pixels": {},
    }
    images = {}
    for d in directories:
        frames = {n: (d / (n + ".rgb")).read_bytes() for n in names}
        images[d.name] = frames
        levels = json.loads((d / "levels.json").read_text())
        # Samples can miss short states. Compare the order of major milestones.
        first = [
            next((i for i, l in enumerate(levels) if l & mask == mask), -1)
            for mask in [0xFFF, 0x1FFF, 0x3FFF, 0x1FFFF, 0x9FFFF]
        ]
        check(-1 not in first and first == sorted(first), "boot progression")
        mouse = json.loads((d / "mouse.json").read_text())
        check(mouse[0][0] > mouse[1][0] and mouse[0][1] == mouse[1][1], "mouse motion")
        pages = struct.unpack("<10Q", (d / "pages.bin").read_bytes())
        check(pages[2] == 2097152, "page size")
        result["observations"][d.name] = {
            "sampled_run_levels": [hex(x) for x in levels],
            "mouse_xy": mouse,
            "audio": sound(d),
            "memory": [hex(x) for x in pages],
        }
        glyphs(frames["archive"], 88, 184, "ans=0x000000A9=169")
        glyphs(frames["archive"], 88, 224, "ans=0x00000486=1158")
        glyphs(frames["archive"], 88, 248, "ans=0x0000000C=12")
        glyphs(frames["gate"], 8, 56, "1 Gate:")
        before = crop(frames["game"], 334, 242, 48, 48)
        after = crop(frames["move"], 334, 242, 48, 48)
        check(
            after.count(b"\x00\x00\x00") > 300 and before != after,
            "move did not place X",
        )
    a, b = result["observations"].values()
    check(a["memory"] == b["memory"], "paging globals")
    check(a["mouse_xy"] == b["mouse_xy"], "mouse position mismatch")
    check(
        a["audio"]["first_400ms_sha256"] == b["audio"]["first_400ms_sha256"],
        "tone PCM mismatch",
    )
    regions = {
        "boot": [(0, 0, 640, 480)],
        "desktop": [(8, 16, 304, 120), (8, 136, 264, 8), (328, 16, 304, 72)],
        "shell": [(8, 16, 304, 144)],
        "holyc": [(8, 168, 304, 16), (88, 184, 144, 8)],
        "tone": [(8, 192, 304, 8)],
        "file": [(8, 208, 304, 16), (88, 224, 152, 8)],
        "archive": [(8, 232, 304, 16), (88, 248, 144, 8)],
        "game": [(96, 104, 300, 320)],
        "move": [(96, 104, 300, 320)],
        "logic": [(8, 24, 608, 24), (8, 48, 64, 8)],
        "gate": [(8, 24, 608, 32), (8, 56, 64, 8)],
    }
    for n in names:
        ref, port = images["reference"][n], images["port"][n]
        check(len(ref) == len(port) == 640 * 480 * 3, "invalid frame length")
        different = sum(
            ref[i : i + 3] != port[i : i + 3] for i in range(0, len(ref), 3)
        )
        samples = sum(r[2] * r[3] for r in regions[n])
        result["pixels"][n] = {
            "full_frame_differing": different,
            "compared_static": samples,
            "changed_static_regions": sum(
                crop(ref, *r) != crop(port, *r) for r in regions[n]
            ),
        }
        print(
            n,
            different,
            "different pixels across full frame,",
            samples,
            "static pixels checked",
        )
        check(
            result["pixels"][n]["changed_static_regions"] == 0,
            f"changed fixed region: {n}",
        )
    result["trace"] = trace()
    result["qemu"] = subprocess.check_output(
        [os.getenv("QEMU", "qemu-system-x86_64"), "--version"], text=True
    ).splitlines()[0]
    (base / "results.json").write_text(json.dumps(result, indent=2) + "\n")
    print("Paired guest tests passed")


if __name__ == "__main__":
    verify()
