// Kernel/BlkDev/DskStrA, DskStrB and DskDirA. These names are byte
// strings. Paths and extension comparisons are case sensitive.
const std = @import("std");
const abi = @import("abi.zig");
const k = @import("layout").kernel;
const Name = [*:0]const u8;

fn dot(src: Name) callconv(.c) usize {
    var i: usize = 0;
    while (src[i] != 0) : (i += 1) {
        if (src[i] == '.' and src[i + 1] != '/' and src[i + 1] != '.') return @intFromPtr(src) + i;
    }
    return 0;
}
fn rem(src: Name, dst: ?[*]u8) callconv(.c) usize {
    const p = dot(src);
    if (p != 0) {
        if (dst) |d| {
            const after: Name = @ptrFromInt(p + 1);
            var i: usize = 0;
            while (after[i] != 0) : (i += 1) d[i] = after[i];
            d[i] = 0;
        }
        abi.get(u8, p).* = 0;
    } else if (dst) |d| d[0] = 0;
    return @intFromPtr(dst);
}
fn suffix(name: Name, last: u8) bool {
    var count: usize = 0;
    var n: usize = 0;
    while (name[n] != 0) : (n += 1) count += @intFromBool(name[n] == '.');
    return count > 1 and name[n - 2] == '.' and name[n - 1] == last;
}
fn isZ(name: Name) callconv(.c) usize {
    return @intFromBool(suffix(name, 'Z'));
}
fn isC(name: Name) callconv(.c) usize {
    return @intFromBool(suffix(name, 'C'));
}
fn attr(name: Name, old: usize) callconv(.c) usize {
    // A non-.C name does not clear an existing contiguous bit.
    return (old & ~@as(usize, 0x400)) | (isZ(name) << 10) | (isC(name) << 11);
}
fn valid(filename: ?Name) callconv(.c) usize {
    const p = filename orelse return 0;
    if (p[0] == 0) return 0;
    if (p[0] == '.' and (p[1] == 0 or (p[1] == '.' and p[2] == 0))) return 1;
    var n: usize = 0;
    while (p[n] != 0) : (n += 1) {
        if (n >= 37) return 0;
        const map: [*]const u8 = @ptrFromInt(k.char_bmp_filename);
        if (map[p[n] >> 3] & (@as(u8, 1) << @truncate(p[n])) == 0) return 0;
    }
    return 1;
}
fn convert(dest: [*]u8, p: ?Name) callconv(.c) usize {
    const dst: [*]volatile u8 = dest;
    for (0..38) |i| dst[i] = 0;
    if (valid(p) == 0) return 0;
    var i: usize = 0;
    while (p.?[i] != 0) : (i += 1) dst[i] = p.?[i];
    return 1;
}
fn compareCluster(a: usize, b: usize) callconv(.c) usize {
    return abi.get(usize, a + 88).* -% abi.get(usize, b + 88).*;
}
fn split(s: Name) [2][]const u8 {
    const d = dot(s);
    const all = std.mem.span(s);
    if (d == 0) return .{ "", all };
    const i = d - @intFromPtr(s);
    return .{ all[i + 1 ..], all[0..i] };
}
fn compareName(a: usize, b: usize) callconv(.c) i64 {
    const dir1 = abi.get(u16, a + 48).* & 16;
    const dir2 = abi.get(u16, b + 48).* & 16;
    if (dir1 != dir2) return if (dir2 != 0) 1 else -1;
    const left = split(@ptrFromInt(a + 50));
    const right = split(@ptrFromInt(b + 50));
    for (left, right) |x, y| {
        const n = @min(x.len, y.len);
        for (0..n) |i| if (x[i] != y[i]) return if (x[i] < y[i]) -1 else 1;
        if (x.len != y.len) return if (x.len < y.len) -1 else 1;
    }
    return 0;
}
pub fn install() void {
    abi.bind(0, k, "FileExtDot", dot);
    abi.bind(0, k, "FileExtRem", rem);
    abi.bind(0, k, "IsDotZ", isZ);
    abi.bind(0, k, "IsDotC", isC);
    abi.bind(0, k, "FileAttr", attr);
    abi.bind(0, k, "FileNameChk", valid);
    abi.bind(0, k, "CFileNameTo", convert);
    abi.bind(0, k, "DirEntryCompareName", compareName);
    abi.bind(0, k, "DirEntryCompareClus", compareCluster);
}
test "two dots required and contiguous bit sticks" {
    const eq = std.testing.expectEqual;
    try eq(0, isZ("T.Z"));
    try eq(1, isZ("T.HC.Z"));
    try eq(0, isZ("T.HC.z"));
    try eq(0x800, attr("x.DD", 0xc00));
    try eq(0xc00, attr("x.DD.Z", 0x800));
    var name = "../A.HC.Z".* ++ [_]u8{0};
    var ext: [8]u8 = undefined;
    _ = rem(@ptrCast(&name), &ext);
    try std.testing.expectEqualStrings("HC.Z", std.mem.sliceTo(&ext, 0));
    try std.testing.expectEqualStrings("../A", std.mem.sliceTo(&name, 0));
}
