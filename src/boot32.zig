// Flat protected mode (CS=30h, DS=60h). No paging, interrupts or SSE yet.
const k = @import("layout").kernel;
const pg = @import("paging.zig");

fn ptr(comptime T: type, addr: usize) *align(1) volatile T {
    return @ptrFromInt(addr);
}
fn relocate() void {
    const patch = ptr(u32, k.SYS_BOOT_PATCH_TABLE_BASE).*;
    const base = ptr(u32, k.MEM_BOOT_BASE).*;
    const count = ptr(u32, patch + 1).*;
    for (0..count) |i| {
        const off = ptr(u32, patch + 6 + 4 * i).*;
        ptr(u32, base + off).* +%= base;
    }
    ptr(u32, k.SYS_RUN_LEVEL).* |= 1 << 3;
}

fn pci() void {
    // BIOS32 scans DWORD boundaries, including unaligned paragraphs.
    var p: u32 = 0xe0000;
    while (p < 0x100000) : (p += 4) {
        if (ptr(u32, p).* != 0x5f32335f) continue;
        var sum: u8 = 0;
        const len = @as(usize, ptr(u8, p + 9).*) * 16;
        for (0..len) |i| sum +%= ptr(u8, p + i).*;
        if (sum != 0) continue;
        ptr(u32, k.SYS_PCIBIOS_SERVICE_DIR).* = p;
        ptr(u32, k.SYS_PCIBIOS_SERVICE_CALL).* = ptr(u32, p + 4).*;
        // The original PCI BIOS far call has a register-based firmware ABI.
        asm volatile ("movl $0x1f1d9, %%eax; call *%%eax" ::: "eax", "ebx", "ecx", "edx", "esi", "edi", "memory", "cc");
        return;
    }
    ptr(u32, k.SYS_PCIBIOS_SERVICE_DIR).* = 0;
    ptr(u32, k.SYS_PCI_SERVICES).* = 0;
}

fn fill(addr: u32, n: u32, start: u64, delta: u32) void {
    const slots: [*]volatile u64 = @ptrFromInt(addr);
    var val = start;
    for (0..n) |i| {
        slots[i] = val;
        val += delta;
    }
}
fn pageTables() void {
    const l = pg.Layout.fromPhysical(ptr(u64, k.MEM_PHYSICAL_SPACE).*);
    ptr(pg.Layout, k.MEM_HEAP_BASE).* = l;
    const area: [*]volatile u32 = @ptrFromInt(pg.fixed);
    for (0..@as(u32, @intCast((l.heap - pg.fixed) / 4))) |i| area[i] = 0;
    fill(@intCast(l.pml2), @intCast(l.two_mb), 0x87, pg.page);
    fill(@intCast(l.pml3), @intCast(l.one_gb), l.pml2 | 7, 4096);
    fill(@intCast(l.pml4), @intCast(l.half_tb), l.pml3 | 7, 4096);
}
fn lowPool() void {
    const heap = ptr(u32, k.MEM_HEAP_BASE).*;
    const size = pg.fixed + @as(u32, ptr(u16, k.MEM_E801).*) * 1024 - heap;
    ptr(u64, k.SYS_CODE_BP).* = pg.code_pool;
    ptr(u64, k.SYS_DATA_BP).* = 0;
    if (ptr(u8, k.SYS_MEM_INIT_FLAG).* & 1 != 0) {
        const bytes: [*]volatile u8 = @ptrFromInt(heap);
        const value = ptr(u8, k.SYS_MEM_INIT_VAL).*;
        for (0..size) |i| bytes[i] = value;
    }
    ptr(u64, heap).* = ptr(u32, pg.code_pool + 24).*;
    ptr(u64, pg.code_pool + 24).* = heap;
    ptr(u32, heap + 16).* = 0x6e55424d;
    ptr(u32, heap + 20).* = size >> 9;
    ptr(u32, pg.code_pool + 8).* += size & ~@as(u32, 511);
    ptr(u32, k.SYS_RUN_LEVEL).* |= 1 << 4;
}
export fn _start() linksection(".entry") callconv(.c) noreturn {
    relocate();
    pci();
    pageTables();
    lowPool();
    // KStart64 runs FNINIT, FXSAVE, CPUStructInit and SET_GS_BASE, then
    // hands Adam heap initialization to the second linked unit.
    const adam = k.CORE0_32BIT_INIT + 0x9e;
    ptr(u8, adam).* = 0xe9;
    ptr(u32, adam + 1).* = 0x41000 - (adam + 5);
    // Original push 0 / CALL SYS_ENTER_LONG_MODE. Reset the temporary
    // stack because we entered via a far jump, without a return frame.
    asm volatile ("movl $0x97000, %%esp; jmp *%[cont]"
        :
        : [cont] "r" (@as(u32, k.CORE0_32BIT_INIT + 0x6b)),
        : "memory"
    );
    unreachable;
}
