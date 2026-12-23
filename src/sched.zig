// Kernel/Sched.HC. The entry and exit paths retain the original context
// save/restore, keyboard escape handling, interrupt frame and idle HLT.
const abi = @import("abi.zig");
const k = @import("layout").kernel;
const std = @import("std");
const Task = extern struct {
    addr: usize,
    signature: u32,
    inhibit: u32,
    wake: i64,
    flags: u32,
    display: u32,
    heaps_and_window: [11]usize,
    parent: *Task,
    next: *Task,
    prev: *Task,
    filters: [2]usize,
    sibling: *Task,
    prev_sibling: *Task,
    child: *Task,
    prev_child: *Task,
};
comptime {
    if (@offsetOf(Task, "next") != 0x80) @compileError("CTask ABI");
}
fn link(t: *Task, pred: *Task) void {
    const last = pred.prev;
    pred.prev = t;
    last.next = t;
    t.prev = last;
    t.next = pred;
}
fn unlink(t: *Task) void {
    t.prev.next = t.next;
    t.next.prev = t.prev;
}
fn insert(t: *Task, before: ?*Task) callconv(.c) void {
    const f = abi.irqOff();
    defer abi.restore(f);
    link(t, before orelse asm volatile ("movq %%fs:0,%[p]"
        : [p] "=r" (-> *Task),
    ));
}
fn remove(t: *Task) callconv(.c) void {
    const f = abi.irqOff();
    defer abi.restore(f);
    unlink(t);
}
fn child(t: *Task) callconv(.c) void {
    const f = abi.irqOff();
    defer abi.restore(f);
    const pred = t.parent.prev_child;
    const last = pred.prev_sibling;
    pred.prev_sibling = t;
    last.sibling = t;
    t.prev_sibling = last;
    t.sibling = pred;
}
const Decision = enum { end, skip, run };
fn decide(flags: u32, wake: i64, now: i64) Decision {
    if (flags & 2 != 0) return .end;
    if (flags & 0x204 != 0 or wake > now) return .skip;
    return .run;
}

// Return the action in the low two bits of a temporary value. Allocated
// tasks are 8-byte aligned. No such bits are ever stored in the list.
export fn choose(first: *volatile Task, cpu: usize) callconv(.c) usize {
    var t = first;
    const jiffies: *volatile i64 = @ptrFromInt(k.cnts);
    const ran: *volatile u32 = @ptrFromInt(cpu + 0x10);
    const seth: *volatile usize = @ptrFromInt(cpu + 0x38);
    while (true) {
        switch (decide(t.flags, t.wake, jiffies.*)) {
            .end => return @intFromPtr(t) | 1,
            .run => return @intFromPtr(t),
            .skip => t = t.next,
        }
        if (@intFromPtr(t) == seth.*) {
            const old = ran.*;
            ran.* = old & ~@as(u32, 1);
            if (old & 1 == 0) return 2;
        }
    }
}
fn select() callconv(.naked) void {
    // At RESTORE_RSI_TASK2 all GPRs are already saved. Re-enter the
    // original tails at END_RSI_TASK, idle entry or SET_FS_BASE.
    asm volatile ("movq %rsi,%rdi; movq %gs:0,%rsi; movq %rsp,%r12; andq $-16,%rsp; callq choose; movq %r12,%rsp;" ++
            "movq %rax,%rsi; andq $-4,%rsi; testb $1,%al; jnz 1f; testb $2,%al; jnz 2f;" ++
            "movl $0xcbfb,%edx; jmpq *%rdx;" ++
            "1: movl $0xcb85,%edx; jmpq *%rdx;" ++
            "2: xorl %eax,%eax; movl $0xcc20,%edx; jmpq *%rdx");
}
pub fn install() void {
    abi.bind(0, k, "TaskQueIns", insert);
    abi.bind(0, k, "TaskQueRem", remove);
    abi.bind(0, k, "TaskQueInsChild", child);
    abi.redirect(k._YIELD + 0x40, @intFromPtr(&select));
}
test "yield decisions and queue order" {
    const expect = std.testing.expect;
    try expect(decide(0x206, 100, 0) == .end);
    try expect(decide(0x200, 0, 1) == .skip);
    try expect(decide(4, 0, 1) == .skip);
    try expect(decide(0, 2, 1) == .skip);
    try expect(decide(0, 2, 2) == .run);
    var a: Task = undefined;
    var b: Task = undefined;
    var c: Task = undefined;
    a.prev = &a;
    a.next = &a;
    link(&b, &a);
    link(&c, &a);
    try expect(a.next == &b and b.next == &c and c.next == &a);
    unlink(&b);
    try expect(a.next == &c and c.prev == &a);
}
