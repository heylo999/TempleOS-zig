// Functions used by the live compiler. Offsets and widths follow
// KernelA.HH and CompilerA.HH, where fields need not be naturally aligned.
const std = @import("std");
const abi = @import("abi.zig");
const layout = @import("layout");
const get = abi.get;

const Stack = extern struct {
    top: usize,
    values: [255]usize,
    fn push(s: *Stack, v: usize) void {
        s.top += 1;
        s.values[s.top] = v;
    }
    fn pop(s: *Stack) usize {
        const v = s.values[s.top];
        s.top -= 1;
        return v;
    }
};
const Stacks = extern struct { first: Stack, second: Stack };
fn compare(a: [*:0]const u8, b: [*:0]const u8) i32 {
    var i: usize = 0;
    while (a[i] == b[i]) : (i += 1) if (a[i] == 0) return 0;
    return @as(i32, a[i]) - b[i];
}
const Member = extern struct {
    next: ?*Member,
    left: ?*Member,
    right: ?*Member,
    left_base: ?*Member,
    right_base: ?*Member,
    name: [*:0]const u8,
    class: usize,
    base: usize,
    meta: ?*Meta,
    uses: u32,
};
const Meta = extern struct { next: ?*Meta, name: [*:0]const u8, flags: usize, data: usize };
const Class = extern struct {
    header: [84]u8,
    stars: u8,
    raw: u8,
    flags: u16,
    members: ?*Member,
    by_base: ?*Member,
    last: ?*Member,
    base: ?*Class,
    fwd: ?*Class,
};
const IC = extern struct {
    next: *IC,
    prev: *IC,
    code: u16,
    precedence: u16,
    count: i16,
    last_start: i16,
    flags: usize,
    data: usize,
    line: usize,
    class: usize,
    class2: usize,
    arg1: u16,
    rest: [22]u8,
    res: u16,
    tail: [10]u8,
    pointed: u8,
    body: [131]u8,
    fn emit(ic: *IC, comptime n: usize, value: usize) void {
        const pos: usize = @intCast(ic.count);
        // ICU24 stores four bytes but advances by three.
        const T = std.meta.Int(.unsigned, if (n == 3) 32 else 8 * n);
        get(T, @intFromPtr(&ic.body) + pos).* = @truncate(value);
        ic.count += n;
    }
    fn skip(ic: *IC, comptime mode: usize) ?*IC {
        var p = ic;
        while (p.code != 0) {
            p = p.prev;
            switch (mode) {
                0 => if (p.code > 2) return p,
                1 => if (p.code != 1 and p.code != 3) return p,
                2 => if (p.code >= 2) return p,
                else => unreachable,
            }
        }
        return null;
    }
};
comptime {
    if (@sizeOf(Class) != 128 or @offsetOf(IC, "body") != 101 or @offsetOf(Member, "uses") != 72)
        @compileError("HolyC record layout");
}

const Front = struct {
    pub fn MemberMetaFind(name: [*:0]const u8, m: *Member) callconv(.c) ?*Meta {
        var p = m.meta;
        while (p) |meta| : (p = meta.next) if (compare(meta.name, name) == 0) return meta;
        return null;
    }
    pub fn MemberMetaData(name: [*:0]const u8, m: *Member) callconv(.c) usize {
        const meta = MemberMetaFind(name, m) orelse return 0;
        return meta.data;
    }
    pub fn MemberFind(name: [*:0]const u8, class: ?*Class) callconv(.c) ?*Member {
        var current = class;
        while (current) |cl| : (current = cl.base) {
            var p = cl.members;
            while (p) |m| {
                const order = compare(m.name, name);
                if (order == 0) {
                    m.uses +%= 1;
                    return m;
                }
                p = if (order <= 0) m.left else m.right;
            }
        }
        return null;
    }
    pub fn MemberClassBaseFind(target: usize, class: *Class) callconv(.c) ?*Member {
        var p = class.by_base;
        while (p) |m| {
            if (m.base == target) return m;
            p = if (target < m.base) m.left_base else m.right_base;
        }
        return null;
    }
    pub fn PrsPush(s: *Stacks, v: usize) callconv(.c) void {
        s.first.push(v);
    }
    pub fn PrsPop(s: *Stacks) callconv(.c) usize {
        return s.first.pop();
    }
    pub fn PrsPush2(s: *Stacks, v: usize) callconv(.c) void {
        s.second.push(v);
    }
    pub fn PrsPop2(s: *Stacks) callconv(.c) usize {
        return s.second.pop();
    }
    pub fn PrsPopDeref(s: *Stacks) callconv(.c) void {
        const op = s.first.pop();
        const class = s.first.pop();
        if (op & 0xffff != 0x24) {
            s.first.push(class);
            s.first.push(op);
        }
    }
    pub fn PrsKeyWord(cc: usize) callconv(.c) i64 {
        if (get(usize, cc + 16).* == 0x100) {
            const h = get(usize, cc + 0xd8).*;
            if (h != 0 and get(u32, h + 16).* & 512 != 0) return get(i64, h + 24).*;
        }
        return -1;
    }
};

const Opt = struct {
    pub fn OptLabelFwd(start: usize) callconv(.c) usize {
        var p = start;
        while (get(usize, p + 16).* != 0) p = get(usize, p + 16).*;
        return p;
    }
    pub fn OptClassFwd(start: *Class) callconv(.c) *Class {
        var p = start;
        while (p.fwd) |f| p = f;
        return p;
    }
    pub fn CmpRawType(cl: ?*Class) callconv(.c) usize {
        return if (cl) |p| OptClassFwd(p).raw else 0;
    }
    pub fn CmpRawTypePointed(cl: ?*Class) callconv(.c) usize {
        const p = cl orelse return 0;
        return CmpRawType(if (p.stars == 0) p else @ptrFromInt(@intFromPtr(p) - 128));
    }
    pub fn CmpMinTypePointed(ic: *IC, pt: i64) callconv(.c) void {
        if (ic.pointed != 14 and pt > 0 and pt < ic.pointed) ic.pointed = @intCast(pt);
    }
    pub fn CmpOffset2Reg(offset: usize, regs: [*]const usize) callconv(.c) i64 {
        for (0..16) |i| if (regs[i * 2] == offset) return @intCast(i);
        return -1;
    }
    pub fn OptSetNOP1(ic: *IC) callconv(.c) void {
        ic.code = 1;
        ic.flags = 0;
        ic.arg1 &= 255;
        ic.res &= 255;
    }
    pub fn OptSetNOP2(ic: *IC, delta: usize) callconv(.c) void {
        ic.code = 3;
        ic.data = delta;
        ic.arg1 &= 255;
        ic.res &= 255;
    }
    pub fn OptLag(ic: *IC) callconv(.c) ?*IC {
        return ic.skip(0);
    }
    pub fn OptLag1(ic: *IC) callconv(.c) ?*IC {
        return ic.skip(1);
    }
    pub fn OptLag2(ic: *IC) callconv(.c) ?*IC {
        return ic.skip(2);
    }
    pub fn OptLead1(ic: *IC) callconv(.c) ?*IC {
        var p = ic.next;
        while (p.code == 1 or p.code == 3) p = p.next;
        return if (p.code == 0) null else p;
    }
};

const Back = struct {
    pub fn ICU8(ic: *IC, b: usize) callconv(.c) void {
        ic.emit(1, b);
    }
    pub fn ICU16(ic: *IC, w: usize) callconv(.c) void {
        ic.emit(2, w);
    }
    pub fn ICU24(ic: *IC, d: usize) callconv(.c) void {
        ic.emit(3, d);
    }
    pub fn ICU32(ic: *IC, d: usize) callconv(.c) void {
        ic.emit(4, d);
    }
    pub fn ICU64(ic: *IC, q: usize) callconv(.c) void {
        ic.emit(8, q);
    }
    pub fn ICRex(ic: *IC, b: usize) callconv(.c) void {
        if (b & 255 != 0) ic.emit(1, b);
    }
    pub fn ICOpSizeRex(ic: *IC, b: usize) callconv(.c) void {
        ic.emit(1, 0x66);
        ICRex(ic, b);
    }
    pub fn ICPushRegs(ic: *IC, mask: usize) callconv(.c) void {
        for (0..16) |i| if ((mask >> @intCast(i)) & 1 != 0) {
            if (i > 7) ic.emit(1, 0x49);
            ic.emit(1, 0x50 + (i & 7));
        };
    }
    pub fn ICPopRegs(ic: *IC, mask: usize) callconv(.c) void {
        for (0..16) |j| {
            const i = 15 - j;
            if ((mask >> @intCast(i)) & 1 != 0) {
                if (i > 7) ic.emit(1, 0x49);
                ic.emit(1, 0x58 + (i & 7));
            }
        }
    }
    pub fn ICZero(ic: *IC, r: usize) callconv(.c) void {
        if (r > 7) ic.emit(3, 0xc0334d + ((r & 7) * 9 << 16)) else ic.emit(2, 0xc033 + (r * 9 << 8));
    }
    pub fn ICTest(ic: *IC, r: usize) callconv(.c) void {
        ic.emit(3, 0xc08548 + @as(usize, if (r > 7) 5 else 0) + ((r & 7) * 9 << 16));
    }

    // BackLib.HC returns encoding kind, REX, ModRM and SIB packed in a word.
    pub fn ICModr1(reg: usize, ty: usize, operand: usize, disp: i64) callconv(.c) usize {
        const raw = ty & 255;
        const mode = (ty & 0xffff);
        var rex: usize = if (raw < 10) 0x40 else 0x48;
        if (reg > 7) rex += 4;
        const r = reg & 7;
        const base = operand & 7;
        var kind: usize = 0;
        var modrm: usize = r << 3;
        var sib: usize = 0;
        var omit = raw >= 6 or r < 4;
        if (mode >= 0x2000 and mode < 0x4000) {
            modrm += 5;
            kind = 7;
        } else if (mode >= 0x1000 and mode < 0x2000) {
            const b = operand & 255;
            const idx = (operand >> 8) & 255;
            if (b > 7 and b < 32) rex += 1;
            if (idx & 15 > 7) rex += 2;
            sib = (idx & 0xc0) | ((idx & 7) << 3);
            modrm += 4;
            if (b == 32) {
                sib |= 5;
                kind = 6;
            } else {
                sib |= base;
                const m = displacement(disp, base);
                modrm += m << 6;
                kind = 4 + m;
            }
        } else if (mode >= 0x800 and mode < 0x1000) {
            if (operand > 7) rex += 1;
            const m = displacement(disp, base);
            modrm += base + (m << 6);
            kind = 1 + m;
        } else if (mode >= 0x400 and mode < 0x800) {
            if (operand > 7) rex += 1;
            modrm += 0xc0 + base;
            omit = raw >= 6 or (r < 4 and base < 4);
        } else return rex << 8;
        if (rex == 0x40 and omit) rex = 0;
        return kind | (rex << 8) | (modrm << 16) | (sib << 24);
    }
    fn displacement(d: i64, base: usize) usize {
        if (d == 0 and base != 5) return 0;
        return if (d >= -128 and d <= 127) 1 else 2;
    }
};

pub fn install(header: usize) void {
    @setEvalBranchQuota(20000);
    inline for (.{ Front, Opt, Back }) |group| {
        inline for (@typeInfo(group).@"struct".decls) |decl| {
            abi.bind(header, layout.compiler, decl.name, @field(group, decl.name));
        }
    }
}

test "packed IC encoding and ICU24 overhang" {
    const eq = std.testing.expectEqual;
    var ic: IC = undefined;
    ic.count = 0;
    Back.ICU24(&ic, 0x12345678);
    try eq(3, ic.count);
    try eq(0x12, ic.body[3]);
    Back.ICPushRegs(&ic, 0x101);
    Back.ICPopRegs(&ic, 0x101);
    try std.testing.expectEqualSlices(u8, &.{ 0x50, 0x49, 0x50, 0x49, 0x58, 0x58 }, ic.body[3..9]);
    try eq(0xc14d00, Back.ICModr1(8, 0x40a, 9, 0));
    try eq(0x454802, Back.ICModr1(0, 0x80a, 5, 0));
    try eq(0x050007, Back.ICModr1(0, 0x2006, 0, 0));
}
test "operator stack preserves non-deref pairs" {
    var s = std.mem.zeroes(Stacks);
    Front.PrsPush(&s, 19);
    Front.PrsPush(&s, 0x12340024);
    Front.PrsPopDeref(&s);
    try std.testing.expectEqual(0, s.first.top);
    Front.PrsPush(&s, 22);
    Front.PrsPush(&s, 0x25);
    Front.PrsPopDeref(&s);
    try std.testing.expectEqual(0x25, Front.PrsPop(&s));
    try std.testing.expectEqual(22, Front.PrsPop(&s));
}

test "member metadata, inherited member usage and operand class lookup" {
    var meta = Meta{ .next = null, .name = "label", .flags = 0, .data = 0x539 };
    var m: Member = undefined;
    m.meta = &meta;
    m.name = "field";
    m.uses = 0;
    m.base = 42;
    m.left = null;
    m.right = null;
    var parent = std.mem.zeroes(Class);
    parent.members = &m;
    var child = std.mem.zeroes(Class);
    child.base = &parent;
    child.by_base = &m;
    const expect = std.testing.expect;
    try expect(Front.MemberMetaFind("label", &m) == &meta);
    try expect(Front.MemberMetaData("label", &m) == 0x539);
    try expect(Front.MemberMetaData("absent", &m) == 0);
    try expect(Front.MemberFind("field", &child) == &m and m.uses == 1);
    try expect(Front.MemberClassBaseFind(42, &child) == &m);
}
