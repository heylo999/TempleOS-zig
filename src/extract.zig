// Host tool, restricted to the pinned release. No character set conversion.
const std = @import("std");
const arc = @import("archive.zig");
const rs = @import("redsea.zig");
const mem = std.mem;
const alloc = std.heap.page_allocator;
var ctrl: arc.Ctrl = undefined;
var stack: [4096]u8 = undefined;
var files: usize = 0;
var packed_files: usize = 0;
var encoded: usize = 0;

fn expand(raw: []const u8) ![]u8 {
    if (raw.len < 17 or mem.readInt(u64, raw[0..8], .little) != raw.len) return error.BadHeader;
    const n = mem.readInt(u64, raw[8..16], .little);
    const kind = raw[16];
    if (n > 0x20000000 or kind < 1 or kind > 3) return error.BadHeader;
    const out = try alloc.alloc(u8, n);
    errdefer alloc.free(out);
    if (kind == 1) {
        if (raw.len - 17 != n) return error.BadLength;
        @memcpy(out, raw[17..]);
    } else {
        ctrl.init(kind, &stack);
        ctrl.src = raw.ptr;
        ctrl.src_pos = 136;
        ctrl.src_size = raw.len * 8;
        ctrl.dst = out.ptr;
        ctrl.dst_size = n;
        arc.expand(&ctrl);
        if (ctrl.dst_pos != n or ctrl.sp != ctrl.stack) return error.ShortStream;
    }
    // Independent check in the other direction, including dictionary reuse.
    const back = try alloc.alloc(u8, n + 21);
    defer alloc.free(back);
    @memset(back, 0);
    const selected: u8 = @intCast(arc.determine(out.ptr, n));
    ctrl.init(selected, &stack);
    ctrl.src = out.ptr;
    ctrl.src_size = n;
    ctrl.dst = back.ptr;
    ctrl.dst_pos = 136;
    ctrl.dst_size = (n + 17) * 8;
    arc.compress(&ctrl);
    const fits = arc.finish(&ctrl) != 0 and ctrl.src_pos == n;
    const size = if (fits) (ctrl.dst_pos + 7) / 8 else n + 17;
    mem.writeInt(u64, back[0..8], size, .little);
    mem.writeInt(u64, back[8..16], n, .little);
    back[16] = if (fits) selected else 1;
    if (!fits) @memcpy(back[17..size], out);
    if (mem.eql(u8, raw, back[0..size])) encoded += 1;
    packed_files += 1;
    return out;
}

fn visit(image: []const u8, dir: std.fs.Dir, entry: rs.Entry, depth: u8) anyerror!void {
    const data = try entry.data(image);
    if (depth > 32 or data.len % 64 != 0 or data.len < 128) return error.BadDirectory;
    var i: usize = 128;
    while (i < data.len) : (i += 64) {
        if (data[i + 2] == 0) continue;
        const e = try rs.Entry.parse(data[i..]);
        if (mem.eql(u8, e.name, ".") or mem.eql(u8, e.name, "..")) return error.InvalidName;
        if (e.attr & 16 != 0) {
            try dir.makePath(e.name);
            var child = try dir.openDir(e.name, .{ .no_follow = true });
            defer child.close();
            try visit(image, child, e, depth + 1);
        } else {
            const raw = try e.data(image);
            const compressed = e.attr & 0x400 != 0;
            if (compressed and !mem.endsWith(u8, e.name, ".Z")) return error.BadName;
            const name = if (compressed) e.name[0 .. e.name.len - 2] else e.name;
            const bytes = if (compressed) try expand(raw) else raw;
            defer if (compressed) alloc.free(bytes);
            try dir.writeFile(.{ .sub_path = name, .data = bytes });
            files += 1;
        }
    }
}
pub fn main() !void {
    const cwd = std.fs.cwd();
    const image = try cwd.readFileAlloc(alloc, "reference/TempleOS.ISO", 17350656);
    defer alloc.free(image);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(image, &digest, .{});
    if (!mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), "5d0fc944e5d89c155c0fc17c148646715bc1db6fa5750c0b913772cfec19ba26")) return error.WrongRelease;
    try cwd.makePath("build/original");
    var dir = try cwd.openDir("build/original", .{});
    defer dir.close();
    try visit(image, dir, try rs.root(image, 88), 0);
    std.debug.print("{d} files, {d} archives, {d} byte-exact re-encodings\n", .{ files, packed_files, encoded });
    if (files != 652 or packed_files != 645 or encoded != 645) return error.RoundTripMismatch;
}
