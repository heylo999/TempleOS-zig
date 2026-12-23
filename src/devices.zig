const abi = @import("abi.zig");
const k = @import("layout").kernel;
const std = @import("std");
const get = abi.get;
const out = abi.out;

const Gate = extern struct {
    low: u16,
    selector: u16,
    attr: u16,
    mid: u16,
    high: u32,
    reserved: u32,
    fn address(g: Gate) usize {
        return g.low | (@as(usize, g.mid) << 16) | (@as(usize, g.high) << 32);
    }
    fn create(addr: usize, kind: usize, dpl: usize) Gate {
        return .{ .low = @truncate(addr), .selector = 0x40, .attr = @truncate(0x8000 + (kind << 8) + (dpl << 13)), .mid = @truncate(addr >> 16), .high = @truncate(addr >> 32), .reserved = 0 };
    }
};
fn gate(irq: usize) *volatile Gate {
    return @ptrFromInt(get(usize, k.dev).* + 16 * irq);
}
fn intGet(irq: usize) callconv(.c) usize {
    return gate(irq).*.address();
}
fn intSet(irq: usize, handler: usize, kind: usize, dpl: usize) callconv(.c) usize {
    const f = abi.irqOff();
    defer abi.restore(f);
    const prev = intGet(irq);
    gate(irq).* = Gate.create(handler, kind, dpl);
    return prev;
}
fn pics() callconv(.c) void {
    // 8259 ICWs and original mask. Only timer and cascade start enabled.
    out(0x20, 0x11);
    out(0xa0, 0x11);
    out(0x21, 0x20);
    out(0xa1, 0x28);
    out(0x21, 4);
    out(0xa1, 2);
    out(0x21, 0x0d);
    out(0xa1, 9);
    out(0x21, 0xfa);
    out(0xa1, 0xff);
}

const shift = 0x200;
const ctrl = 0x400;
const caps = 0x1000;
const tables = [_]usize{ k.NORMAL_KEY_SCAN_DECODE_TABLE, k.SHIFT_KEY_SCAN_DECODE_TABLE, k.CTRL_KEY_SCAN_DECODE_TABLE };
fn keyTable(flags: usize, upper: bool, control: bool) usize {
    if (flags & ctrl != 0 or control) return 2;
    return @intFromBool((flags & shift != 0 or upper) != (flags & caps != 0));
}
fn scan2char(sc: usize) callconv(.c) usize {
    if (sc & 0x80 != 0 or sc & 127 >= 80) return 0;
    return get(u8, tables[keyTable(sc, false, false)] + (sc & 127)).*;
}
fn char2scan(ch: i64, flags: usize) callconv(.c) usize {
    if (flags != 0) {
        const src = tables[keyTable(flags, ch >= 'A' and ch <= 'Z', ch < 26)];
        for (0..80) |i| if (get(u8, src + i).* == ch) return flags | i;
        return flags;
    }
    for (tables, [_]usize{ 0, shift, ctrl }) |src, mask| {
        for (0..80) |i| if (get(u8, src + i).* == ch) return mask | i;
    }
    return 0;
}

fn port61() u8 {
    return asm volatile ("inb $0x61,%%al"
        : [value] "={al}" (-> u8),
        :
        : "memory"
    );
}
fn divisor(frequency: u64) u16 {
    // HolyC returns F64 bits in RAX. Keep the x87 extended intermediate
    // and FISTTP truncation from KMisc.HC, including the original PIT rate.
    const hz: f64 = 1201471.0;
    var ticks: i64 = undefined;
    asm volatile ("fldl (%[hz]); fdivl (%[fr]); fisttpll (%[dst])"
        :
        : [hz] "r" (&hz),
          [fr] "r" (&frequency),
          [dst] "r" (&ticks),
        : "memory"
    );
    return @intCast(std.math.clamp(ticks, 1, 65535));
}
fn sound(note: usize) callconv(.c) void {
    const ona: u8 = @truncate(note);
    const mute: *volatile u8 = @ptrFromInt(k.SYS_SEMAS + 17 * 128);
    const lock: *u32 = @ptrFromInt(k.SYS_SEMAS + 5 * 128);
    if (mute.* & 1 != 0 or @atomicRmw(u32, lock, .Or, 1, .acquire) & 1 != 0) return;
    defer _ = @atomicRmw(u32, lock, .And, 0xfffffffe, .release);
    const playing = get(u8, k.scrncast + 67);
    if (ona == 0) {
        playing.* = 0;
        out(0x61, port61() & 0xfc);
    } else if (ona != playing.*) {
        playing.* = ona;
        const period = divisor(abi.call1(k.Ona2Freq, ona));
        out(0x43, 0xb6);
        out(0x42, @truncate(period));
        out(0x42, @truncate(period >> 8));
        out(0x61, port61() | 3);
    }
    if (abi.call0(k.IsDbgMode) == 0 and get(u8, k.scrncast + 65).* != 0) {
        const node = abi.call1(k.ACAlloc, 25);
        get(u8, node + 24).* = ona;
        get(usize, node + 16).* = abi.call0(k.tS);
        const tail = get(usize, k.scrncast + 8).*;
        const next = get(usize, tail).*;
        get(usize, tail).* = node;
        get(usize, node).* = next;
        get(usize, node + 8).* = tail;
        get(usize, next + 8).* = node;
    }
}
pub fn install() void {
    abi.bind(0, k, "IntEntryGet", intGet);
    abi.bind(0, k, "IntEntrySet", intSet);
    abi.bind(0, k, "IntsInit", pics);
    abi.bind(0, k, "Char2ScanCode", char2scan);
    abi.bind(0, k, "ScanCode2Char", scan2char);
    abi.bind(0, k, "Snd", sound);
}
test "IDT field encoding, scan precedence and PIT truncation" {
    const g = Gate.create(0xffffabcd76543210, 14, 3);
    try std.testing.expectEqual(0xee00, g.attr);
    try std.testing.expectEqual(0xffffabcd76543210, g.address());
    try std.testing.expectEqual(2, keyTable(ctrl | caps, true, false));
    try std.testing.expectEqual(0, keyTable(shift | caps, false, false));
    try std.testing.expectEqual(2730, divisor(@bitCast(@as(f64, 440))));
}
