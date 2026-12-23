const abi = @import("abi.zig");
const k = @import("layout").kernel;
const pg = @import("paging.zig");
const arc = @import("archive.zig");
const get = abi.get;

fn initAdam() void {
    // CSysFixedArea and CHeapCtrl in Kernel/KernelA.HH. The list head
    // points eight bytes before next_um because CMemUsed.next is at +8.
    const heap = 0x101188;
    const task = 0x100300;
    get(usize, heap).* = pg.code_pool;
    get(u32, heap + 8).* = 0x56536348;
    get(usize, heap + 0x50).* = heap + 0x48;
    get(usize, heap + 0x58).* = heap + 0x48;
    get(usize, heap + 0x28).* = task;
    get(usize, task + 0x20).* = heap;
    get(usize, task + 0x28).* = heap;
    get(u32, task + 8).* = 0x536b7354;
    get(u32, k.SYS_RUN_LEVEL).* |= 1 << 6;
}

export fn _start() linksection(".entry") callconv(.naked) void {
    asm volatile ("callq init64; movl $0x9fde,%eax; jmpq *%rax");
}

export fn init64() callconv(.c) void {
    initAdam();
    @import("mouse.zig").install();
    @import("names.zig").install();
    @import("cache.zig").install();
    abi.bind(0, k, "LoadPass2", @import("loader.zig").pass2);
    @import("display.zig").install();
    @import("devices.zig").install();
    @import("memory.zig").install();
    @import("sched.zig").install();
    abi.bind(0, k, "_ARC_ENTRY_GET", arc.advance);
    abi.bind(0, k, "ArcDetermineCompressionType", arc.determine);
    abi.bind(0, k, "ArcExpandBuf", arc.expand);
    abi.bind(0, k, "ArcCompressBuf", arc.compress);
    abi.bind(0, k, "ArcFinishCompression", arc.finish);
}
