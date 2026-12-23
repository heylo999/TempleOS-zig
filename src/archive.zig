// Kernel/Compress.HC. Stored positions count bytes on the plain side and
// bits on the compressed side. The same code runs on the host and in ring 0.
const std = @import("std");

const Entry = extern struct {
    next: ?*Entry,
    base: u16,
    ch: u8,
    pad: [5]u8,
};

pub const Ctrl = extern struct {
    src_pos: usize,
    src_size: usize,
    dst_pos: usize,
    dst_size: usize,
    src: [*]const u8,
    dst: [*]u8,
    min_bits: usize,
    literals: usize,
    cur: ?*Entry,
    next: ?*Entry,
    bits: usize,
    width: usize,
    sp: [*]u8,
    stack: [*]u8,
    free: usize,
    limit: usize,
    saved: usize,
    used: usize,
    last: usize,
    entries: [4096]Entry,
    heads: [4096]?*Entry,

    pub fn init(c: *Ctrl, kind: u8, stack: [*]u8) void {
        @memset(std.mem.asBytes(c), 0);
        c.sp = stack;
        c.stack = stack;
        c.min_bits = if (kind == 2) 7 else 8;
        c.literals = @as(usize, 1) << @intCast(c.min_bits);
        c.free = c.literals;
        c.width = c.min_bits + 1;
        c.limit = 2 * c.literals;
        c.saved = 0xffffffff;
        c.used = 1;
        advance(c);
        c.used = 1;
    }

    fn insert(c: *Ctrl, base: usize, ch: usize) void {
        const e = c.cur.?;
        e.base = @intCast(base);
        e.ch = @intCast(ch);
        e.next = c.heads[base];
        c.heads[base] = e;
        c.used = 1;
    }

    fn read(c: *Ctrl) usize {
        const pos = c.src_pos;
        c.src_pos += c.width;
        const i = pos >> 3;
        var word: usize = c.src[i];
        if (pos % 8 + c.width > 8) word |= @as(usize, c.src[i + 1]) << 8;
        if (pos % 8 + c.width > 16) word |= @as(usize, c.src[i + 2]) << 16;
        return (word >> @intCast(pos % 8)) & (c.limit - 1);
    }

    fn write(c: *Ctrl, code: usize) void {
        const i = c.dst_pos >> 3;
        const word = code << @intCast(c.dst_pos % 8);
        c.dst[i] |= @truncate(word);
        if (word > 255) c.dst[i + 1] |= @truncate(word >> 8);
        if (word > 65535) c.dst[i + 2] |= @truncate(word >> 16);
    }

    fn drain(c: *Ctrl) void {
        while (c.dst_pos < c.dst_size and c.sp != c.stack) {
            c.sp -= 1;
            c.dst[c.dst_pos] = c.sp[0];
            c.dst_pos += 1;
        }
    }
};

comptime {
    if (@sizeOf(Entry) != 16 or @offsetOf(Ctrl, "entries") != 152 or
        @sizeOf(Ctrl) != 98456) @compileError("CArcCtrl ABI");
}

// Look one slot ahead. At 12 bits the original skips the first index
// on entry and recycles a leaf, unlinking it from its parent's chain.
pub fn advance(c: *Ctrl) callconv(.c) void {
    if (c.used & 1 == 0) return;
    c.used &= ~@as(usize, 1);
    c.cur = c.next;
    c.bits = c.width;
    if (c.width < 12) {
        c.next = &c.entries[c.free];
        c.free += 1;
        if (c.free == c.limit) {
            c.width += 1;
            c.limit *= 2;
        }
    } else {
        while (true) {
            c.free += 1;
            if (c.free == c.limit) c.free = c.literals;
            if (c.heads[c.free] == null) break;
        }
        const e = &c.entries[c.free];
        c.next = e;
        var link = &c.heads[e.base];
        while (link.*) |node| {
            if (node == e) {
                link.* = node.next;
                break;
            }
            link = &node.next;
        }
    }
}

pub fn determine(src: [*]const u8, size: usize) callconv(.c) usize {
    for (src[0..size]) |ch| if (ch >= 128) return 3;
    return 2;
}

pub fn expand(c: *Ctrl) callconv(.c) void {
    c.drain();
    if (c.dst_pos == c.dst_size or c.sp != c.stack) return;
    var prev = c.saved;
    if (prev == 0xffffffff) {
        prev = c.read();
        c.dst[c.dst_pos] = @truncate(prev);
        c.dst_pos += 1;
        advance(c);
        c.last = prev;
    }
    while (c.dst_pos < c.dst_size and c.src_pos + c.width <= c.src_size) {
        const original = c.read();
        var code = original;
        if (&c.entries[original] == c.cur) {
            c.sp[0] = @truncate(c.last);
            c.sp += 1;
            code = prev;
        }
        while (code >= c.literals) {
            const e = &c.entries[code];
            c.sp[0] = e.ch;
            c.sp += 1;
            code = e.base;
        }
        c.sp[0] = @intCast(code);
        c.sp += 1;
        c.last = code;
        c.insert(prev, code);
        advance(c);
        c.drain();
        prev = original;
    }
    c.saved = prev;
}

pub fn compress(c: *Ctrl) callconv(.c) void {
    var base = c.saved;
    if (base == 0xffffffff) {
        base = c.src[c.src_pos];
        c.src_pos += 1;
    }
    while (c.src_pos < c.src_size and c.dst_pos + c.bits <= c.dst_size) {
        advance(c);
        while (c.src_pos < c.src_size) {
            const ch = c.src[c.src_pos];
            c.src_pos += 1;
            var p = c.heads[base];
            while (p) |e| : (p = e.next) {
                if (e.ch == ch) {
                    base = (@intFromPtr(e) - @intFromPtr(&c.entries)) / 16;
                    break;
                }
            } else {
                c.write(base);
                c.dst_pos += c.bits;
                c.insert(base, ch);
                base = ch;
                break;
            }
        }
    }
    c.saved = base;
}

pub fn finish(c: *Ctrl) callconv(.c) usize {
    if (c.dst_pos + c.bits > c.dst_size) return 0;
    c.write(c.saved);
    // Deliberate asymmetry in ArcFinishCompression.
    c.dst_pos += c.width;
    return 1;
}

test "resumable expansion keeps partially drained codes across calls" {
    const source = "ABABABAABABABAABABABAABABABAABABABAABABABAABABABA";
    var a: Ctrl = undefined;
    var scratch: [4096]u8 = undefined;
    var out: [source.len]u8 = undefined;
    var buf = [_]u8{0} ** 64;
    a.init(2, &scratch);
    a.src = source.ptr;
    a.src_size = source.len;
    a.dst = &buf;
    a.dst_size = buf.len * 8;
    compress(&a);
    try std.testing.expectEqual(1, finish(&a));
    const bits = a.dst_pos;
    a.init(2, &scratch);
    a.src = &buf;
    a.src_size = bits;
    a.dst = &out;
    for (1..source.len + 1) |end| {
        a.dst_size = end;
        expand(&a);
        try std.testing.expectEqual(end, a.dst_pos);
    }
    try std.testing.expectEqualSlices(u8, source, &out);
}
