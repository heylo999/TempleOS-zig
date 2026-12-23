# TempleOS 5.030 · partial Zig port
![TempleOS-zig screenshot](evidence/port/shell.png)

This live DVD boots the original TempleOS environment with freestanding Zig code in its startup, kernel and HolyC compiler. **The rewrite is incomplete.** It uses Terry A. Davis’s original kernel and compiler binaries and all of the original HolyC applications. Both the Zig code and the retained components execute in the guest. The release image is a required build input and is included for offline builds.

[Porting report](docs/REPORT.md) · [Subsystem map](docs/MAPPING.md) · [Reference provenance](reference/README.md)

## Boot the supplied ISO

Use a legacy BIOS x86-64 PC virtual machine with VGA, an IDE CD-ROM, a PS/2 keyboard and mouse, and at least 512 MiB of RAM. This example uses a virtual CD with **no hard drive**. Run it from the folder containing the supplied ISO.

```sh
qemu-system-x86_64 -machine pc,accel=tcg -cpu qemu64 -m 512 -smp 1 \
  -vga std -net none -boot d -cdrom TempleOS-Zig-partial.iso
```

Answer **N** to the hard drive installation prompt to use the live CD. Answer **N** to the tour prompt to reach the HolyC shell. Try these two lines in the left window.

```c
I64 Sq(I64 n){return n*n;}
Sq(13);
```

The expected result includes `ans=0x000000A9=169`. To hear the emulated PC speaker, use a QEMU audio backend available on your machine. For example, on a Linux host with PulseAudio support, add `-audiodev pa,id=pcspk` and use `-machine pc,accel=tcg,pcspk-audiodev=pcspk`. The automated tests use WAV output instead.

The original hard drive installer builds its own kernel from the original sources. It will not install this Zig integration. The tested configuration has no persistent storage. Do not attach a physical drive or a disk containing valuable data. TempleOS runs application code with kernel privileges and includes disk formatting tools.

## Rebuild offline

The verified host was Linux x86-64 with Zig **0.14.1**, GNU Make 4.4.1, NASM 2.16.03, GNU binutils 2.44 and Python 3.12. QEMU 10.0.13 with SeaBIOS 1.16.3 was used for the paired tests. The build uses only Python's standard library. The optional original decoder check also requires a C++ compiler. No host runtime is linked into the guest.

From the directory containing `build.zig`, with the tools on PATH, run the following.

```sh
zig build
sha256sum build/TempleOS-Zig-partial.iso
zig build check
zig build test
zig build smp
python3 tests/oracle.py
```

The expected SHA-256 for the mixed DVD is `9b9bdf8baf47328fb859e7ea36dc97cf44ef05a138c5a375a774674d45230db1`. The Zig build entry invokes the same Makefile as `make`, `make check`, `make test` and `make smp`. The `zig build run` target starts graphical QEMU with the rebuilt image. On this Cloud machine only, the locally provisioned tools are under `/workspace/scratch/bin`. Use `export PATH=/workspace/scratch/bin:$PATH` and `export ZIG_GLOBAL_CACHE_DIR=/workspace/scratch/zigcache` here.

| Command | What it does |
|---|---|
| `zig build extract` | Expands the 652 original files to `build/original/`, verifies file hashes and generates TOSB export addresses in `build/layout.zig`. |
| `zig build` | Builds the x86 protected-mode and x86-64 long-mode programs, assembles the DVD handoff and writes the mixed ISO. Retains linkable ELF files for inspection. |
| `zig build check` | Runs Zig tests, checks media boundaries and archive outputs, and generates the inventory and include tables. |
| `zig build test` | Also compares CPU rejection, boots both discs under identical virtual hardware, types HolyC commands, exercises a game and an application, records PC speaker output and checks Zig execution in the QEMU trace. |
| `zig build smp` | Boots each disc with two CPUs and 2,304 MiB to exercise the separate data heap. |
| `python3 tests/oracle.py` | After extraction, compiles the original on-disc Linux decoder and compares all 645 decompressed files directly against its output. |

The tests write new measurements under `build/verification/`. The source package keeps the recorded measurements separately under `evidence/`. The original source tree includes embedded binary DolDoc resources and non-UTF-8 characters. Use the original editor in the guest to read it faithfully. The host extractor removes only the outer compression suffix and preserves the expanded bytes.

## File guide

- `src/` contains the new Zig implementations, linker script and 16-bit BIOS handoff.
- `tools/image.py` validates the pinned input and creates the mixed boot image. `tools/mapping.py` maps original symbols to Zig code and execution evidence.
- `reference/` contains the untouched release, upstream checksums and independent expanded-file hashes.
- `tests/` contains the headless QEMU driver, media and comparison tests, and an optional independent decoder check.
- `docs/` records the architecture, verification methods, observed differences and unported code.

The original operating system, texts, art, sounds, programs and credits remain those of Terry A. Davis and their credited contributors. The name of this development archive describes its contents. No branding or diagnostic text was added to the guest.
