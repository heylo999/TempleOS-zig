// Kernel/KMain.HC and Display.HC. The original bitmap, fonts and reversed
// byte table stay live, so edits or replacements by HolyC are respected.
const abi = @import("abi.zig");
const k = @import("layout").kernel;
const get = abi.get;
const Text = extern struct {
    column: i64,
    flags: usize,
    image: usize,
    rows: i64,
    cols: i64,
    font: usize,
    aux_font: usize,
    vga: usize,
    text: usize,
    borders: [16]u8,
};
const t: *Text = @ptrFromInt(k.text);
fn graphics() bool {
    return get(u32, k.SYS_RUN_LEVEL).* & 2 != 0;
}
fn planes() void {
    abi.out(0x3c4, 2);
    abi.out(0x3c5, 15);
}
fn clear(address: usize, n: usize) void {
    const b: [*]volatile u8 = @ptrFromInt(address);
    for (0..n) |i| b[i] = 0;
}
fn copy(dest: usize, src: usize, n: usize) void {
    const d: [*]volatile u8 = @ptrFromInt(dest);
    const s: [*]volatile u8 = @ptrFromInt(src);
    for (0..n) |i| d[i] = s[i];
}
fn init() callconv(.c) void {
    t.font = k.sys_font_std;
    t.aux_font = k.sys_font_cyrillic;
    const alias = get(usize, k.dev + 16).*;
    t.vga = alias + 0xa0000;
    t.text = alias + 0xb8000;
    t.cols = 80;
    if (graphics()) {
        t.rows = 60;
        planes();
        clear(t.vga, 38400);
        t.image = abi.call2(k.CAlloc, 38400, 0);
        for (2..14) |i| t.borders[i] = @intCast(i);
    } else {
        t.rows = 25;
        clear(t.text, 4000);
        get(u64, k.text + 74).* = 0xbbbfc9dabab3cdc4;
        get(u32, k.text + 82).* = 0xbcd9c8c0;
    }
}

fn visible(flags: *usize, ch: usize) bool {
    if (flags.* & 4 != 0) return true;
    if (ch == '$') {
        if (flags.* & 1 != 0) {
            flags.* &= ~@as(usize, 1);
            if (flags.* & 2 == 0) return false;
        } else {
            flags.* |= 3;
            return false;
        }
    }
    flags.* &= ~@as(usize, 2);
    return flags.* & 1 == 0;
}
fn raw(ch: usize) callconv(.c) void {
    if (!visible(&t.flags, ch)) return;
    if (ch == '\t' or ch == '\n') {
        raw(32);
        const width = if (ch == '\t') @as(i64, 8) else t.cols;
        while (@rem(t.column, width) != 0) raw(32);
        return;
    }
    if (ch == 8) {
        t.column -%= 1;
        raw(32);
        t.column -%= 1;
        return;
    }
    if (get(u8, k.char_bmp_displayable +% (ch >> 3)).* & (@as(u8, 1) << @truncate(ch)) == 0) return;
    var row = @rem(@divTrunc(t.column, t.cols), t.rows);
    const col = @rem(t.column, t.cols);
    const scroll = t.flags & 8 != 0 and t.column != 0 and row == 0 and col == 0;
    if (graphics()) {
        planes();
        if (scroll) {
            copy(t.image, t.image + 640, 38400 - 640);
            clear(t.image + 38400 - 640, 640);
            copy(t.vga, t.image, 38400);
            t.column -= t.cols;
            row = t.rows - 1;
        }
        const flags = abi.irqOff();
        const pos: usize = @bitCast(col + row * 640);
        const font: [*]const u8 = @ptrFromInt(t.font + 8 * (ch & 255));
        const reverse: [*]const u8 = @ptrFromInt(get(usize, k.rev_bits_table).*);
        for (0..8) |line| {
            const index = pos +% (line * 80);
            const plane: *volatile u8 = @ptrFromInt(t.vga +% index);
            const value = reverse[font[line]];
            get(u8, t.image +% index).* = value;
            plane.* = value;
        }
        abi.restore(flags);
    } else {
        if (scroll) {
            const pitch: usize = @intCast(2 * t.cols);
            const n = pitch * @as(usize, @intCast(t.rows - 1));
            copy(t.text, t.text + pitch, n);
            clear(t.text + n, pitch);
            t.column -= t.cols;
            row = t.rows - 1;
        }
        const cell: *volatile u16 = @ptrFromInt(t.text +% @as(usize, @bitCast((row * t.cols + col) * 2)));
        cell.* = @as(u8, @truncate(ch)) | @as(u16, 0x0f00);
    }
    t.column +%= 1;
}
pub fn install() void {
    abi.bind(0, k, "SysGrInit", init);
    abi.bind(0, k, "RawPutChar", raw);
}
test "DolDoc delimiters, doubled dollar and raw dollar flag" {
    const expect = @import("std").testing.expect;
    var flags: usize = 0;
    for ("$FG,5$") |ch| try expect(!visible(&flags, ch));
    try expect(visible(&flags, 'A'));
    try expect(!visible(&flags, '$'));
    try expect(visible(&flags, '$'));
    flags = 4;
    try expect(visible(&flags, '$'));
}
