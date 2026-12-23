// Kernel/SerialDev/Mouse.HC. The PS/2 IRQ handler and command protocol
// still supply the hardware samples. Use the same intermediate x87 stores.
const k = @import("layout").kernel;
const abi = @import("abi.zig");
const std = @import("std");
const get = abi.get;
const one: u64 = @bitCast(@as(f64, 1));
const eight: u64 = @bitCast(@as(f64, 8));

fn grid() callconv(.c) void {
    for (0..3) |i| {
        get(u8, k.ms_grid + i).* = 0;
        get(u64, k.ms_grid + 8 + 8 * i).* = eight;
        get(u64, k.ms_grid + 32 + 8 * i).* = 0;
        get(u64, k.ms_grid + 56 + 8 * i).* = one;
    }
}
fn init() callconv(.c) void {
    const state: [*]volatile u8 = @ptrFromInt(k.ms);
    const prev: [*]volatile u8 = @ptrFromInt(k.ms_last);
    for (0..168) |i| {
        state[i] = 0;
        prev[i] = 0;
    }
    for (0..3) |i| get(u64, k.ms + 96 + 8 * i).* = one;
    state[162] = 1;
    const t = asm volatile ("rdtsc; shlq $32,%%rdx; orq %%rdx,%%rax"
        : [t] "={rax}" (-> u64),
        :
        : "rdx", "cc"
    );
    get(u64, k.ms + 128).* = t;
    get(u64, k.ms + 136).* = @bitCast(@as(f64, 0.350));
    grid();
}
fn scaled(x: i64, scale: u64) i64 {
    var v: i64 = undefined;
    asm volatile ("fildll (%[x]); fmull (%[s]); fstpl (%[v]); fldl (%[v]); fisttpll (%[v])"
        :
        : [x] "r" (&x),
          [s] "r" (&scale),
          [v] "r" (&v),
        : "memory"
    );
    return v;
}
fn snapped(x: i64, spacing: u64, offset: u64) i64 {
    var bits: u64 = undefined;
    asm volatile ("fildll (%[x]); fdivl (%[s]); fstpl (%[b])"
        :
        : [x] "r" (&x),
          [s] "r" (&spacing),
          [b] "r" (&bits),
        : "memory"
    );
    bits = abi.call1(k._TRUNC, bits);
    asm volatile ("fldl (%[b]); fmull (%[s]); fstpl (%[b]); fldl (%[b]); faddl (%[off]); fisttpll (%[b])"
        :
        : [s] "r" (&spacing),
          [off] "r" (&offset),
          [b] "r" (&bits),
        : "memory"
    );
    return @bitCast(bits);
}
fn update(x: i64, y: i64, z: i64, left: usize, right: usize) callconv(.c) void {
    for ([_]i64{ x, y, z }, 0..) |val, i| {
        const off = i * 8;
        const pre = scaled(val, get(u64, k.ms + 96 + off).*) +% get(i64, k.ms + 72 + off).*;
        get(i64, k.ms + 48 + off).* = pre;
        get(i64, k.ms + off).* = if (get(u8, k.ms_grid).* != 0)
            snapped(pre, get(u64, k.ms_grid + 8 + off).*, get(u64, k.ms_grid + 32 + off).*)
        else
            pre;
    }
    for ([_]i64{ 639, 479 }, 0..) |limit, i| {
        const pos = get(i64, k.ms + i * 8);
        const text = get(i64, k.ms + 24 + i * 8);
        pos.* = std.math.clamp(pos.*, 0, limit);
        text.* = pos.* >> 3;
        const max = get(i64, k.text + 32 - 8 * i).*;
        if (text.* >= max) {
            text.* = max - 1;
            pos.* = max * 8 - 1;
        }
    }
    const scan: *usize = @ptrFromInt(k.kbd);
    for ([_]usize{ left, right }, 0..) |value, i| {
        get(u8, k.ms + 160 + i).* = @truncate(value);
        const bit = @as(usize, 1) << @intCast(16 + i);
        if (value & 255 != 0) {
            _ = @atomicRmw(usize, scan, .Or, bit, .seq_cst);
        } else {
            _ = @atomicRmw(usize, scan, .And, ~bit, .seq_cst);
        }
    }
}
pub fn install() void {
    abi.bind(0, k, "GridInit", grid);
    abi.bind(0, k, "MsInit", init);
    abi.bind(0, k, "MsUpdate", update);
}
test "mouse multiplication truncates toward zero" {
    const half: u64 = @bitCast(@as(f64, 0.5));
    try std.testing.expectEqual(-3, scaled(-7, half));
    try std.testing.expectEqual(3, scaled(7, half));
}
