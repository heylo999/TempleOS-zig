"""Headless boot and live keyboard, mouse, HolyC, graphics and sound tests."""

import json
import os
import struct
import subprocess
import time
import zlib
from pathlib import Path

OUT = Path("build/verification").resolve()
REF = Path("reference/TempleOS.ISO")
PORT = Path("build/TempleOS-Zig-partial.iso")
QEMU = os.getenv("QEMU", "qemu-system-x86_64")
COMMON = [
    "-machine",
    "pc,accel=tcg,pcspk-audiodev=pcspk",
    "-cpu",
    "qemu64",
    "-smp",
    "1",
    "-m",
    "512",
    "-vga",
    "std",
    "-net",
    "none",
    "-display",
    "none",
    "-no-reboot",
    "-rtc",
    "base=2017-12-15T15:02:00,clock=vm",
    "-boot",
    "d",
    "-monitor",
    "none",
    "-d",
    "in_asm",
    "-dfilter",
    "0x40000..0x477ff",
]


def check(ok, why):
    if not ok:
        raise AssertionError(why)


def png(path, raw):
    def chunk(tag, data):
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data))
        )

    scan = b"".join(b"\0" + raw[i : i + 1920] for i in range(0, len(raw), 1920))
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">2I5B", 640, 480, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(scan))
        + chunk(b"IEND", b"")
    )


class Guest:
    def __init__(self, label, iso):
        self.dir = OUT / label
        self.dir.mkdir(parents=True, exist_ok=True)
        self.wav = self.dir / "speaker.wav"
        self.trace = self.dir / "guest.trace"
        self.frames = {}
        args = [
            QEMU,
            *COMMON,
            "-qmp",
            "stdio",
            "-cdrom",
            str(iso),
            "-D",
            str(self.trace),
            "-audiodev",
            f"wav,id=pcspk,path={self.wav}",
        ]
        self.p = subprocess.Popen(
            args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
        )
        check("QMP" in self.recv(), "expected QMP greeting")
        self.cmd("qmp_capabilities")

    def recv(self):
        line = self.p.stdout.readline()
        check(line, "QEMU stopped before completing the test")
        return json.loads(line)

    def cmd(self, command, **kw):
        print(
            json.dumps({"execute": command, "arguments": kw}),
            file=self.p.stdin,
            flush=True,
        )
        while True:
            msg = self.recv()
            if "event" in msg:
                continue
            if "error" in msg:
                raise RuntimeError(msg)
            return msg["return"]

    def key(self, *keys):
        self.cmd(
            "send-key",
            keys=[{"type": "qcode", "data": x} for x in keys],
            **{"hold-time": 28},
        )
        time.sleep(0.065)

    def type(self, text):
        for c in text:
            shift = c.isupper() or c in '#"():+{}*<>_'
            key = dict(zip('#"():+{}*<>_', "3'90;=[]8,.-")).get(c, c.lower())
            key = {
                "\n": "ret",
                ";": "semicolon",
                "'": "apostrophe",
                "/": "slash",
                " ": "spc",
                ".": "dot",
                ",": "comma",
                "=": "equal",
                "-": "minus",
                "[": "bracket_left",
                "]": "bracket_right",
            }.get(key, key)
            self.key(*(["shift", key] if shift else [key]))

    def shot(self, name):
        tmp = self.dir / "frame.ppm"
        self.cmd("screendump", filename=str(tmp))
        header = b"P6\n640 480\n255\n"
        data = tmp.read_bytes()
        check(
            data.startswith(header) and len(data) == len(header) + 921600,
            "not 640x480 RGB",
        )
        self.frames[name] = data[len(header) :]
        (self.dir / (name + ".rgb")).write_bytes(self.frames[name])
        png(self.dir / (name + ".png"), self.frames[name])
        print(self.dir.name, name, flush=True)

    def mem(self, addr, count):
        tmp = self.dir / "physical.bin"
        self.cmd("pmemsave", val=addr, size=count, filename=str(tmp))
        return tmp.read_bytes()

    def close(self):
        if self.p.poll() is None:
            self.cmd("quit")
            self.p.wait(timeout=8)

    def run(self):
        try:
            # SYS_RUN_LEVEL, poll for RLf_MP before the long compiler load.
            deadline = time.monotonic() + 35
            seen = []
            while time.monotonic() < deadline:
                level = int.from_bytes(self.mem(0x7C30, 4), "little")
                if not seen or seen[-1] != level:
                    seen.append(level)
                if (level & 4095) == 4095:
                    break
                time.sleep(0.08)
            time.sleep(0.50)
            self.shot("boot")
            while time.monotonic() < deadline:
                level = int.from_bytes(self.mem(0x7C30, 4), "little")
                if seen[-1] != level:
                    seen.append(level)
                if level & (1 << 19):
                    break
                time.sleep(0.15)
            print("levels", [hex(x) for x in seen], flush=True)
            self.levels = seen
            check(seen[-1] & (1 << 19), "OnceExe timeout")
            (self.dir / "levels.json").write_text(json.dumps(seen))
            # Compare the live memory layout and the actual initializer results.
            (self.dir / "pages.bin").write_bytes(self.mem(0x7C00 + 0x1640, 80))
            time.sleep(2.6)
            self.shot("desktop")
            self.key("n")
            time.sleep(0.65)
            self.key("n")
            time.sleep(0.9)
            self.shot("shell")
            self.type("I64 Sq(I64 n){return n*n;}\n")
            time.sleep(0.5)
            self.type("Sq(13);\n")
            time.sleep(1.1)
            self.shot("holyc")
            self.type("Snd(60);Sleep(700);Snd;\n")
            time.sleep(1.3)
            self.shot("tone")
            self.type('StrLen(FileRead("/StartOS.HC.Z"));\n')
            time.sleep(1.2)
            self.shot("file")
            self.type('StrLen(ExpandBuf(CompressBuf("abcabcabcabc",12)));\n')
            time.sleep(1.2)
            self.shot("archive")
            self.type('ExeFile("/Demo/Games/TicTacToe");\n')
            time.sleep(3.0)
            self.shot("game")
            self.mouse = [struct.unpack("<qq", self.mem(0x7C00 + 0x4368, 16))]
            self.cmd(
                "input-send-event",
                events=[{"type": "btn", "data": {"button": "left", "down": True}}],
            )
            time.sleep(0.28)
            self.cmd(
                "input-send-event",
                events=[{"type": "btn", "data": {"button": "left", "down": False}}],
            )
            time.sleep(0.7)
            self.cmd(
                "input-send-event",
                events=[{"type": "rel", "data": {"axis": "x", "value": -70}}],
            )
            time.sleep(0.7)
            self.shot("move")
            self.mouse.append(struct.unpack("<qq", self.mem(0x7C00 + 0x4368, 16)))
            (self.dir / "mouse.json").write_text(json.dumps(self.mouse))
            self.key("ctrl", "alt", "c")
            time.sleep(1.1)
            self.type('ExeFile("/Apps/Logic/Run");\n')
            time.sleep(2.2)
            self.shot("logic")
            self.type("AND\n")
            time.sleep(0.9)
            self.shot("gate")
        finally:
            self.close()
        return self


if __name__ == "__main__":
    Guest("port", PORT).run()
    Guest("reference", REF).run()
