// Kernel/KLoad.HC, second pass over an already resolved CBinFile.
// Binding happens only for the pinned compiler during the boot transition.
const abi = @import("abi.zig");
const layout = @import("layout");
const k = layout.kernel;
const get = abi.get;
fn isCompiler(header: usize, table: usize) bool {
    if (get(u32, k.SYS_RUN_LEVEL).* & (1 << 12) != 0 or
        table != header + layout.table_offset or get(usize, header + 24).* != layout.size) return false;
    var id: u32 = 2166136261;
    const bytes: [*]const u8 = @ptrFromInt(table);
    for (bytes[0 .. layout.size - layout.table_offset]) |byte| id = (id ^ byte) *% 16777619;
    return id == layout.table_id;
}
pub fn pass2(table: usize, base: usize, _: usize) callconv(.c) void {
    if (isCompiler(base - 32, table)) @import("holyc.zig").install(base - 32);
    var p = table;
    while (get(u8, p).* != 0) {
        const kind = get(u8, p).*;
        const n: usize = get(u32, p + 1).*;
        p += 5;
        while (get(u8, p).* != 0) p += 1;
        p += 1;
        switch (kind) {
            20 => p += 4 * n,
            21, 22 => p += 4 * n + 4,
            23, 24 => p += 4 * n + 8,
            25 => {
                _ = abi.call0(base + n);
            },
            else => {},
        }
    }
}
