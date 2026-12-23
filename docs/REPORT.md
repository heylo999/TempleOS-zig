# TempleOS 5.030 porting and verification report

**Status — working partial port.** The DVD boots a real TempleOS system and executes freestanding Zig code in protected mode and long mode. The ISO still requires the 5.030 kernel and compiler binaries. The shell, desktop, applications, games and much of the kernel and compiler still execute the original implementation. The complete language-only rewrite and exact behavioral equivalence remain unfulfilled.

[Build and run instructions](../README.md) · [Original-to-Zig map](MAPPING.md) · [Reference and hashes](../reference/README.md) · [Measured results](../evidence/results.json)

## What is running

The reference was the full 17,350,656-byte TempleOS ISO. Its MD5 matched the checksum at templeos.org. The build pins its SHA-256 and validates the expanded files against digests made with the original Linux TOSZ decoder. The original source, including text containing nonstandard bytes and embedded binary resources, was retained without text conversion. The binary and text content of every RedSea file is unchanged.

The port uses a staged integration so the original OS can boot throughout the rewrite. The ISO system area contains a 991-byte x86 protected-mode program at DVD sector 1 and a 13,928-byte x86-64 program at sector 3. The El Torito record still points at sector 21. Its original first 442 bytes run through the end of the kernel realignment. A real-mode extension reads the extra sectors before the original register handoff. Of the 17,350,656 bytes in each image, 13,416 positions differ. All changes are confined to the otherwise empty system area and the DVD boot sector. Sector 22 through the end of the disc is identical.

The loader enters Zig at physical address `0x40000` after the original bootstrap loads flat data selectors. Zig performs relocation and memory initialization. The original CPU transition and FPU/GS setup run before the long-mode Zig entry at `0x41000`. Zig sets up Adam's heap and selects implementations for **41 kernel functions**. The second pass of the module loader selects **34 compiler functions** for the initial compiler module based on run level, length, table location and a table fingerprint. The task selector has an additional internal assembly handoff. The original symbol values remain available to callers. In RAM, selected entries branch to wrappers that translate the HolyC calling convention to the Zig C ABI. See [exports.tsv](../evidence/exports.tsv) for locations.

Both modules are statically linked freestanding programs. There is no host API, emulation layer, screenshot playback or additional splash text in the guest. The build uses Make, Zig, binutils, NASM and Python on the host. The original code retained in this build still includes a substantial amount of assembly. New assembly covers the real-mode extension, ABI and register transitions, low-level hardware access and x87 operations.

## Verification performed

The main paired run used QEMU 10.0.13 with the PC machine, TCG, one qemu64 CPU, 512 MiB RAM, standard VGA, BIOS firmware, a PS/2 keyboard and mouse, IDE optical media, an emulated PC speaker and no networking or hard disk. Both runs started the RTC at 2017-12-15 15:02:00 with the guest clock. The test driver issues QMP keyboard and mouse input and reads screenshots and selected memory fields. It does not write test code into the guest.

| Check | Result and extent |
|---|---|
| Rebuild | A clean build in another directory produced an identical ISO, confirmed with `cmp`. SHA-256 is `9b9bdf8baf47328fb859e7ea36dc97cf44ef05a138c5a375a774674d45230db1`. |
| Original files | All 652 stored files matched, along with their surrounding RedSea sectors. All expanded hashes matched. Direct byte comparisons with the original TOSZ decoder passed for all 645 archives. |
| Compression | Zig reconstructed all 645 archives byte-for-byte, including headers. There were 525 seven-bit, 119 eight-bit and one stored archive, plus seven ordinary files. These counts apply to the pinned DVD. |
| Native tests | Zig reported 14 passing tests including the root test that imports the test modules. They cover table boundaries, extent rejection, allocation, scheduling, cache collisions, name rules, interrupts, input, speaker divisor, display delimiters, compiler helpers and streaming expansion. |
| Boot | The compiler-loading framebuffer matched in all 307,200 pixels. Run-level samples in both guests reached `0x19ffff` and had the expected milestone order. The samples skipped different short-lived intermediate states. |
| CPU rejection | With QEMU's qemu32 CPU, the original 64-bit requirement message and its VGA text attributes matched byte-for-byte. This path exits before the Zig kernel code. |
| Page tables | The ten live 64-bit memory globals matched. The observed 2 MiB page size, PML2 at `0x102000`, PML3 at `0x506000`, PML4 at `0x509000` and heap base at `0x50a000` agree. Individual page table entries were not exhaustively compared. |
| SMP | A second pair booted to the desktop with two CPUs and 2,304 MiB RAM. Both reported two CPUs, code pool `0x1007a8` and separate data pool `0x23ff8000`. The SMP trace includes BlkPoolInit. The interactive suite used the one-CPU pair. |
| HolyC and filesystem | Both guests defined and ran a function returning 169 for the square of 13. Reading `/StartOS.HC.Z` returned a 1,158-byte string. A guest CompressBuf and ExpandBuf round trip returned length 12. The test matches the returned glyphs against the original font. |
| Input and programs | Both guests accepted N at the installation and tour prompts. TicTacToe drew the same board, placed X on the first click and displayed O for the next turn. Mouse coordinates changed from (320, 240) to (285, 240) on both. Ctrl-Alt-C returned control. Logic accepted AND and advanced to the next gate prompt. |
| Audio | Both guests played note 60 for a requested 700 ms and stopped it. The first 400 ms of the 44.1 kHz stereo PCM stream had identical bytes and 174 rising edges on the left channel. The total recordings, including subsequent game sounds, contain 74,479 and 74,530 frames respectively. Total duration and all notes have not been matched. |
| Execution coverage | The single-CPU TCG translation trace contains both Zig entry addresses, the scheduling selector and 68 of the 75 bound functions, comprising 36 kernel and 32 compiler functions. Trace presence is evidence of code reached during the run. It gives no branch coverage or proof of general equivalence. |

### Pixel comparisons

The table describes the [recorded run](../evidence/results.json). Each frame contains 307,200 pixels. The first numeric column counts every differing RGB pixel, with no mask. The second gives the areas asserted to match exactly by `tests/compare.py`. All selected regions matched. The [repeat run](../evidence/repeat.json) had different whole-frame counts and also passed the selected comparisons.

| Frame | Full-frame differences | Exact pixels checked in selected regions |
|---|---:|---:|
| [Compiler loading](../evidence/port/boot.png) | 0 | 307,200 |
| [Desktop](../evidence/port/desktop.png) | 649 | 60,480 |
| [Live shell](../evidence/port/shell.png) | 1,403 | 43,776 |
| [HolyC](../evidence/port/holyc.png) | 890 | 6,016 |
| [Speaker command](../evidence/port/tone.png) | 2,093 | 2,432 |
| [Source file read](../evidence/port/file.png) | 2,214 | 6,080 |
| [Archive round trip](../evidence/port/archive.png) | 1,293 | 6,016 |
| [TicTacToe](../evidence/port/game.png) | 648 | 96,000 |
| [After click and motion](../evidence/port/move.png) | 1,150 | 96,000 |
| [Logic](../evidence/port/logic.png) | 693 | 15,104 |
| [After AND](../evidence/port/gate.png) | 653 | 19,968 |

The reference images with the same names are in [evidence/reference](../evidence/reference/). In the recorded desktop pair, all 649 differences fell in the first 16 scanlines. In later frames the changes also include cursor cells, elapsed-time fields and the autocomplete title. The snapshots were taken on independently running machines. The measurements establish neither frame-by-frame synchronization nor equal performance. No displayed clock or counters were modified to force a match.

## Remaining differences and limitations

1. **The original binaries are essential.** This is a mixed implementation with in-memory bindings. It cannot yet be built into an operating system from the Zig sources alone. Rebuilding the OS from inside the guest, installing to a hard disk, creating a new DVD in TempleOS or using its RAM boot path can discard the integration. No install or persistent-write test was performed.
2. **The boot contract is version-specific.** The extra BIOS reads, code in low RAM at `0x40000–0x477ff`, and the changed bytes of selected functions are observable to programs inspecting the disc, disassembling code or using that memory. A failed extra BIOS read leaves the original kernel entry intact. The test requires the Zig entry addresses and selected functions in the trace, so that fallback cannot qualify as a passing port. The compiler fingerprint is an identification check for this disc. It is not a general module authenticator.
3. **The implementation can affect timing and diagnostics.** Extra call frames, stack alignment, new instruction addresses and execution times can affect traces, breakpoints, exception unwinding, debugger views and timing-sensitive tasks. Exact behavior under task kills, IRQ pressure, memory exhaustion, malformed files, overlapping accesses or unusual hardware has not been established. No intentional UI, string, artwork, name or gameplay edits were made.
4. **Subsystems remain unported.** The retained components include most task lifecycle and device management, kernel libraries, the first module-loading pass, most of HolyC's lexer, parser, optimizer, assembler and backend, Adam, DolDoc, windowing, shell, editor and all end-user programs. The [subsystem map](MAPPING.md) distinguishes new code from retained code. The source analysis covers the tree and selected execution paths. It does not specify every observable behavior or dynamic dependency.
5. **Compatibility coverage is bounded.** Tests cover two PC configurations in QEMU and one CPU-rejection path. There is no validation on physical machines, other releases or arbitrary disk images, and no exhaustive coverage of the documented quirks, every HolyC program, graphical effects, alternate fonts, every game, music library, recording mode, or input combination. The timed input test may require a repeat on a heavily loaded host. The first 400 ms comparison does not imply full audio equivalence.

The user-facing behavior outside these tests remains an open compatibility question. No known difference is designated an approved change.

## Evidence files

- [Build and test log](../evidence/check.log) and [clean build log](../evidence/clean-build.log)
- [File inventory](../evidence/inventory.tsv), [literal include edges](../evidence/includes.tsv) and [relative exports](../evidence/exports.tsv)
- [Live comparison](../evidence/results.json), [repeat comparison](../evidence/repeat.json), [CPU rejection](../evidence/bios.json) and [two-CPU check](../evidence/smp.json)
- [Original recording](../evidence/reference/speaker.wav) and [mixed-build recording](../evidence/port/speaker.wav)
- [Guest translation trace](../evidence/port/guest.trace) and [x86-64 link addresses](../evidence/kernel64.nm)
