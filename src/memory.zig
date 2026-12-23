// Port of paging helpers, BlkPoolAdd/Init and the non-task allocator in
// Kernel/Mem. All addresses below refer to the hardware identity mapping.
const std = @import("std");
const abi = @import("abi.zig");
const k = @import("layout").kernel;
const get = abi.get;

const Block = extern struct { next: ?*Block, last: usize, signature: u32, pages: u32 };
const unused = 0x6e55424d;
const Pool = extern struct {
    flags: usize,
    total: usize,
    used: usize,
    head: ?*Block,
    large: usize,
    small: [256]?*Block,
    big: [55]?*Block,

    fn lock(self: *Pool) usize {
        const flags = abi.irqOff();
        while (@atomicRmw(usize, &self.flags, .Or, 1, .acquire) & 1 != 0) asm volatile ("pause");
        return flags;
    }
    fn unlock(self: *Pool, flags: usize) void {
        _ = @atomicRmw(usize, &self.flags, .And, ~@as(usize, 1), .release);
        abi.restore(flags);
    }
    fn add(self: *Pool, block: *Block, n: usize) void {
        block.next = self.head;
        block.pages = @intCast(n);
        block.signature = unused;
        self.total += n << 9;
        self.head = block;
    }
    fn pop(link: *?*Block) ?*Block {
        const b = link.* orelse return null;
        link.* = b.next;
        return b;
    }
    fn take(self: *Pool, wanted: usize) ?*Block {
        var n = wanted;
        var index: usize = 9;
        if (n < 256) {
            if (pop(&self.small[n])) |b| return b;
        } else {
            // Bsr(pags - 2) + 1, even for an exact power of two.
            index = 64 - @clz(n - 2);
            n = (@as(usize, 1) << @intCast(index)) + 2;
            if (pop(&self.big[index])) |b| return b;
        }
        var link = &self.head;
        while (link.*) |b| : (link = &b.next) {
            if (b.pages < n) continue;
            if (b.pages == n) return pop(link);
            b.pages -= @intCast(n);
            const end: *Block = @ptrFromInt(@intFromPtr(b) + (@as(usize, b.pages) << 9));
            end.pages = @intCast(n);
            return end;
        }
        // The source pre-increments i, including on the small-block path.
        index += 1;
        while (index < 55) : (index += 1) if (pop(&self.big[index])) |b| return b;
        return null;
    }
    fn allocate(self: *Pool, n: usize) ?*Block {
        const b = self.take(n) orelse return null;
        self.used += @as(usize, b.pages) << 9;
        return b;
    }
    fn release(self: *Pool, b: *Block) void {
        const n: usize = b.pages;
        b.signature = unused;
        self.used -= n << 9;
        const list = if (n < 256) &self.small[n] else &self.big[63 - @clz(n - 2)];
        b.next = list.*;
        list.* = b;
    }
};
comptime {
    if (@sizeOf(Pool) != 0x9e0 or @sizeOf(Block) != 24) @compileError("block ABI");
}
fn pool(bp: ?*Pool) *Pool {
    return bp orelse get(*Pool, k.SYS_CODE_BP).*;
}
fn alloc(n: usize, bp: ?*Pool) callconv(.c) ?*Block {
    const p = pool(bp);
    const flags = p.lock();
    defer p.unlock(flags);
    return p.allocate(n);
}
fn free(block: ?*Block, bp: ?*Pool) callconv(.c) void {
    const b = block orelse return;
    const p = pool(bp);
    const flags = p.lock();
    defer p.unlock(flags);
    p.release(b);
}
fn add(p: *Pool, b: *Block, n: usize) callconv(.c) void {
    if (get(u8, k.SYS_MEM_INIT_FLAG).* != 0) {
        const bytes: [*]volatile u8 = @ptrCast(b);
        const value = get(u8, k.SYS_MEM_INIT_VAL).*;
        for (0..n << 9) |i| bytes[i] = value;
    }
    const flags = p.lock();
    defer p.unlock(flags);
    p.add(b, n);
}
fn init(p: *Pool, n: usize) callconv(.c) void {
    const bytes: [*]volatile u8 = @ptrCast(p);
    for (0..@sizeOf(Pool)) |i| bytes[i] = 0;
    const start = @intFromPtr(p);
    const aligned = (start + @sizeOf(Pool) + 511) & ~@as(usize, 511);
    const count = (start + (n << 9) - aligned) >> 9;
    p.total = (n - count) << 9;
    add(p, @ptrFromInt(aligned), count);
}
fn entry(address: usize) callconv(.c) usize {
    if (get(usize, k.MEM_PAGE_SIZE).* & (1 << 30) != 0)
        return get(usize, k.MEM_PML3).* + 8 * (address >> 30);
    return get(usize, k.MEM_PML2).* + 8 * (address >> 21);
}
pub fn install() void {
    abi.bind(0, k, "MemPageTable", entry);
    abi.bind(0, k, "MemPagAlloc", alloc);
    abi.bind(0, k, "MemPagFree", free);
    abi.bind(0, k, "BlkPoolAdd", add);
    abi.bind(0, k, "BlkPoolInit", init);
}
test "split from high end, exact reuse, hash2 and exhaustion" {
    var p = std.mem.zeroes(Pool);
    const mem = try std.testing.allocator.alignedAlloc(u8, 512, 900 * 512);
    defer std.testing.allocator.free(mem);
    p.add(@ptrCast(mem.ptr), 900);
    const a = p.allocate(3).?;
    try std.testing.expectEqual(@intFromPtr(mem.ptr) + 897 * 512, @intFromPtr(a));
    const b = p.allocate(256).?;
    try std.testing.expectEqual(258, b.pages);
    const c = p.allocate(258).?;
    try std.testing.expectEqual(514, c.pages);
    p.release(a);
    p.release(b);
    p.release(c);
    try std.testing.expectEqual(0, p.used);
    try std.testing.expectEqual(a, p.allocate(3).?);
    try std.testing.expectEqual(b, p.allocate(256).?);
    try std.testing.expectEqual(c, p.allocate(258).?);
    try std.testing.expect(p.allocate(512) == null);
}
