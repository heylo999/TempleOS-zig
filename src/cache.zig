// Kernel/BlkDev/DskCache.HC. The hash sentinels are pairs of pointers,
// biased back by 16 bytes, not real 560-byte cache blocks.
const abi = @import("abi.zig");
const k = @import("layout").kernel;
const std = @import("std");
const get = abi.get;

const Node = extern struct {
    next: *Node,
    prev: *Node,
    hash_next: *Node,
    hash_prev: *Node,
    drive: usize,
    blk: usize,
};
const Cache = struct {
    head: *Node,
    table: usize,
    fn bucket(c: Cache, blk: usize) *Node {
        return @ptrFromInt(c.table + 16 * (blk & 8191) - 16);
    }
    fn find(c: Cache, drive: usize, blk: usize) ?*Node {
        const h = c.bucket(blk);
        var p = h.hash_next;
        while (p != h) : (p = p.hash_next)
            if (p.drive == drive and p.blk == blk) return p;
        return null;
    }
    fn append(c: Cache, p: *Node) void {
        const tail = c.head.prev;
        p.prev = tail;
        p.next = c.head;
        tail.next = p;
        c.head.prev = p;
    }
    fn insert(c: Cache, p: *Node) void {
        c.append(p);
        const h = c.bucket(p.blk);
        p.hash_prev = h;
        p.hash_next = h.hash_next;
        p.hash_next.hash_prev = p;
        h.hash_next = p;
    }
};
fn current() Cache {
    return .{ .head = get(*Node, k.blkdev + 48).*, .table = get(usize, k.blkdev + 56).* };
}
fn acquire() bool {
    if (get(usize, k.blkdev + 40).* == 0) return false;
    while (@atomicRmw(u32, sem, .Or, 1, .acquire) & 1 != 0) _ = abi.call0(k._YIELD);
    return true;
}
const sem: *u32 = @ptrFromInt(k.SYS_SEMAS + 11 * 128);
fn release() void {
    _ = @atomicRmw(u32, sem, .And, 0xfffffffe, .release);
}
fn hash(blk: usize) callconv(.c) *Node {
    return current().bucket(blk);
}
fn lookup(drive: usize, blk: usize) callconv(.c) ?*Node {
    return current().find(drive, blk);
}
fn unlink(p: *Node) callconv(.c) void {
    p.prev.next = p.next;
    p.next.prev = p.prev;
    p.hash_next.hash_prev = p.hash_prev;
    p.hash_prev.hash_next = p.hash_next;
}
fn insert(p: *Node) callconv(.c) void {
    current().insert(p);
}
fn copy(to: usize, from: usize) void {
    // Same forward direction as MemCpy, with no red-zone or SIMD use.
    const d: [*]volatile u8 = @ptrFromInt(to);
    const s: [*]const u8 = @ptrFromInt(from);
    for (0..512) |i| d[i] = s[i];
}
fn add(drive: usize, buf: usize, first: usize, count: isize) callconv(.c) void {
    if (!acquire()) return;
    defer release();
    const c = current();
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const p = c.find(drive, first + i) orelse c.head.next;
        unlink(p);
        copy(@intFromPtr(p) + 48, buf + 512 * i);
        p.drive = drive;
        p.blk = first + i;
        c.insert(p);
    }
}
fn invalidate(drive: usize) callconv(.c) void {
    if (!acquire()) return;
    defer release();
    const c = current();
    var p = c.head.prev;
    while (p != c.head) {
        const prev = p.prev;
        if (p.drive == drive) {
            unlink(p);
            p.drive = 0;
            p.blk = 0;
            p.hash_next = p;
            p.hash_prev = p;
            c.append(p);
        }
        p = prev;
    }
}
fn read(drive: usize, buf: *align(1) usize, blk: *align(1) usize, count: *align(1) isize) callconv(.c) void {
    if (!acquire()) return;
    defer release();
    const c = current();
    while (count.* > 0) {
        const p = c.find(drive, blk.*) orelse break;
        copy(buf.*, @intFromPtr(p) + 48);
        count.* -= 1;
        buf.* += 512;
        blk.* += 1;
    }
    while (count.* > 0) {
        const i: usize = @intCast(count.* - 1);
        const p = c.find(drive, blk.* + i) orelse break;
        copy(buf.* + i * 512, @intFromPtr(p) + 48);
        count.* -= 1;
    }
}
pub fn install() void {
    abi.bind(0, k, "DskCacheHash", hash);
    abi.bind(0, k, "DskCacheFind", lookup);
    abi.bind(0, k, "DskCacheQueRem", unlink);
    abi.bind(0, k, "DskCacheQueIns", insert);
    abi.bind(0, k, "DskCacheAdd", add);
    abi.bind(0, k, "DskCacheInvalidate2", invalidate);
    abi.bind(0, k, "RCache", read);
}
test "hash collisions by drive and LRU removal" {
    var head: Node = undefined;
    head.prev = &head;
    head.next = &head;
    var bucket: Node = undefined;
    bucket.hash_next = &bucket;
    bucket.hash_prev = &bucket;
    const c = Cache{ .head = &head, .table = @intFromPtr(&bucket) + 16 };
    var a: Node = undefined;
    var b: Node = undefined;
    a.blk = 0;
    a.drive = 5;
    b.blk = 8192;
    b.drive = 3;
    c.insert(&a);
    c.insert(&b);
    const expect = std.testing.expect;
    try expect(c.find(5, 0) == &a and c.find(3, 8192) == &b and c.find(3, 0) == null);
    try expect(head.next == &a and head.prev == &b);
    unlink(&a);
    try expect(head.next == &b and bucket.hash_prev == &b and c.find(5, 0) == null);
}
