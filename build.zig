const std = @import("std");

/// Both CLIs use the same dependency graph. This also keeps NASM's INCBIN
/// relative to the project root and passes the selected Zig binary through.
pub fn build(b: *std.Build) void {
    const version = @import("builtin").zig_version;
    if (version.major != 0 or version.minor != 14 or version.patch != 1)
        @compileError("Use Zig 0.14.1 for the pinned freestanding toolchain.");
    const targets = .{
        .{ "all", "Produce the bootable DVD image" },
        .{ "extract", "Expand and verify the original RedSea files" },
        .{ "check", "Run native and disc checks" },
        .{ "test", "Also boot and exercise both images in QEMU" },
        .{ "smp", "Compare dual-CPU boots with separate heaps" },
        .{ "run", "Boot the mixed image in QEMU" },
    };
    inline for (targets) |target| {
        const cmd = b.addSystemCommand(&.{ "make", target[0] });
        cmd.setCwd(b.path("."));
        cmd.setEnvironmentVariable("ZIG", b.graph.zig_exe);
        const step = b.step(target[0], target[1]);
        step.dependOn(&cmd.step);
        if (comptime std.mem.eql(u8, target[0], "all")) b.default_step = step;
    }
}
