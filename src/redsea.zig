// Reader for the contiguous 512-byte cluster format on a TempleOS DVD.
// Native directory records have two leading entries (self, parent).
const std = @import("std");
const mem = std.mem;
pub const sector = 512;
pub const Entry = struct {
    name: []const u8,
    attr: u16,
    cluster: u64,
    size: u64,
    date: u64,
    pub fn parse(b: []const u8) !Entry {
        if (b.len < 64) return error.ShortEntry;
        const name = mem.sliceTo(b[2..40], 0);
        if (name.len == 0 or mem.indexOfAny(u8, name, "/\\") != null) return error.InvalidName;
        return .{ .name = name, .attr = mem.readInt(u16, b[0..2], .little), .cluster = mem.readInt(u64, b[40..48], .little), .size = mem.readInt(u64, b[48..56], .little), .date = mem.readInt(u64, b[56..64], .little) };
    }
    pub fn data(e: Entry, image: []const u8) ![]const u8 {
        if (e.cluster > image.len / sector or e.size > image.len - e.cluster * sector) return error.InvalidExtent;
        return image[e.cluster * sector ..][0..e.size];
    }
};

pub fn root(image: []const u8, boot: usize) !Entry {
    if (boot >= image.len / sector) return error.ShortBoot;
    const b = image[sector * boot ..][0..sector];
    if (b[3] != 0x88 or b[510] != 0x55 or b[511] != 0xaa or mem.readInt(u64, b[8..16], .little) != boot) return error.NotRedSea;
    const cluster = mem.readInt(u64, b[24..32], .little);
    if (cluster >= image.len / sector) return error.InvalidExtent;
    const r = try Entry.parse(image[sector * cluster ..]);
    if (r.cluster != cluster or r.attr & 16 == 0) return error.InvalidRoot;
    return r;
}

test "reject short, invalid and overflowing extents" {
    var b = [_]u8{0} ** 512;
    try std.testing.expectError(error.NotRedSea, root(&b, 0));
    try std.testing.expectError(error.ShortEntry, Entry.parse(b[0..63]));
    b[2] = 'x';
    @memset(b[40..48], 255);
    try std.testing.expectError(error.InvalidExtent, (try Entry.parse(&b)).data(&b));
}
