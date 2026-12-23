// Kernel/Mem/PageTables.HC leaves the 1 GiB CPUID branch commented out.
pub const page = 1 << 21;
pub const fixed = 0x100000;
pub const code_pool = fixed + 0x7a8;
pub const Layout = extern struct {
    heap: u64,
    heap_limit: u64,
    page_size: u64,
    mapped: u64,
    two_mb: u64,
    one_gb: u64,
    half_tb: u64,
    pml2: u64,
    pml3: u64,
    pml4: u64,

    pub fn fromPhysical(physical: u64) Layout {
        const mapped = physical + (1 << 32);
        const n2 = (mapped + page - 1) >> 21;
        const n3 = (n2 + 511) >> 9;
        const n4 = (n3 + 511) >> 9;
        const p2 = fixed + 0x2000;
        const p3 = p2 + n3 * 4096;
        const p4 = p3 + n4 * 4096;
        return .{ .heap = p4 + ((n4 + 511) >> 9) * 4096, .heap_limit = 0, .page_size = page, .mapped = mapped, .two_mb = n2, .one_gb = n3, .half_tb = n4, .pml2 = p2, .pml3 = p3, .pml4 = p4 };
    }
};

test "2 MiB mapping and additional 4 GiB alias space across table boundaries" {
    const std = @import("std");
    const l = Layout.fromPhysical(0x100000000);
    try std.testing.expectEqual(4096, l.two_mb);
    try std.testing.expectEqual(8, l.one_gb);
    try std.testing.expectEqual(0x10c000, l.heap);
    const edge = Layout.fromPhysical((1 << 39) - (1 << 32) + 1);
    try std.testing.expectEqual(2, edge.half_tb);
    try std.testing.expectEqual(513, edge.one_gb);
    try std.testing.expectEqual(8192, edge.pml4 - edge.pml3);
}
