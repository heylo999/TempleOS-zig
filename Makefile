ZIG ?= zig
PYTHON ?= python3
OBJCOPY ?= objcopy
FLAGS = -O ReleaseSmall -fno-strip -fno-compiler-rt -fno-stack-check -fno-stack-protector -fno-unwind-tables -fno-PIE -mno-red-zone
ZIGSRC = $(wildcard src/*.zig)
ISO = build/TempleOS-Zig-partial.iso

.DELETE_ON_ERROR:
.PHONY: all test check run extract smp
all: $(ISO)
build:
	mkdir -p build
build/extract: src/extract.zig Makefile src/redsea.zig src/archive.zig | build
	$(ZIG) build-exe src/extract.zig -O ReleaseSafe -femit-bin=$@
build/layout.zig: build/extract tools/image.py reference/TempleOS.ISO reference/expanded.sha256
	build/extract
	$(PYTHON) tools/image.py layout
extract: build/layout.zig
build/dvd.bin: src/dvd.asm reference/TempleOS.ISO | build
	nasm -f bin $< -o $@
build/boot32.ld: src/link.ld Makefile | build
	(echo 'image_base = 0x40000;'; cat $<) > $@
build/kernel64.ld: src/link.ld Makefile | build
	(echo 'image_base = 0x41000;'; cat $<) > $@
build/boot32.elf: src/boot32.zig src/paging.zig build/layout.zig build/boot32.ld
	$(ZIG) build-exe $(FLAGS) -target x86-freestanding-none -mcpu=i686 --script build/boot32.ld --dep layout -Mroot=$< -Mlayout=build/layout.zig -femit-bin=$@
build/kernel64.elf: $(ZIGSRC) build/layout.zig build/kernel64.ld
	$(ZIG) build-exe $(FLAGS) -target x86_64-freestanding-none -mcpu=baseline-mmx-sse-sse2-avx-avx2 --script build/kernel64.ld --dep layout -Mroot=src/kernel64.zig -Mlayout=build/layout.zig -femit-bin=$@
build/%.bin: build/%.elf
	$(OBJCOPY) -O binary $< $@
$(ISO): build/boot32.bin build/kernel64.bin build/dvd.bin tools/image.py
	$(PYTHON) tools/image.py pack
check: all
	$(ZIG) test --dep layout -Mroot=src/tests.zig -Mlayout=build/layout.zig
	$(PYTHON) tests/media.py
test: check
	$(PYTHON) tests/bios.py
	$(PYTHON) tests/boot.py
	$(PYTHON) tests/compare.py
	$(PYTHON) tools/mapping.py
smp: all
	$(PYTHON) tests/smp.py
run: all
	qemu-system-x86_64 -machine pc,accel=tcg -cpu qemu64 -m 512 -smp 1 -net none -boot d -cdrom $(ISO)
