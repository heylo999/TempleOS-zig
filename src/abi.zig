const std = @import("std");

// HolyC uses stack arguments and callee cleanup. Keep the extra HolyC
// non-volatiles, dynamically align the stack for SysV and restore it from
// RBP. The guest build disables the red zone, implicit SIMD use. Selected operations explicitly call x87.
pub fn bridge(comptime name: []const u8, comptime function: anytype) *const fn () callconv(.naked) void {
    const n = @typeInfo(@TypeOf(function)).@"fn".params.len;
    if (n > 5) @compileError("too many HolyC arguments");
    const symbol = "zig_" ++ name;
    return &struct {
        fn entry() callconv(.naked) void {
            comptime {
                @export(&function, .{ .name = symbol });
            }
            asm volatile ("pushq %rbp; movq %rsp,%rbp; pushq %rsi; pushq %rdi;" ++
                    "pushq %r8; pushq %r9; pushq %r10; pushq %r11; andq $-16,%rsp;" ++
                    (if (n > 0) "movq 16(%rbp),%rdi;" else "") ++
                    (if (n > 1) "movq 24(%rbp),%rsi;" else "") ++
                    (if (n > 2) "movq 32(%rbp),%rdx;" else "") ++
                    (if (n > 3) "movq 40(%rbp),%rcx;" else "") ++
                    (if (n > 4) "movq 48(%rbp),%r8;" else "") ++
                    "callq " ++ symbol ++ ";" ++
                    "leaq -48(%rbp),%rsp; popq %r11; popq %r10; popq %r9; popq %r8;" ++
                    "popq %rdi; popq %rsi; popq %rbp; retq $" ++ std.fmt.comptimePrint("{d}", .{n * 8}));
        }
    }.entry;
}

// Keep the original symbol addresses and direct call sites. Only the RAM
// copy of a selected function's entry changes, after its absolute fixups.
pub fn redirect(addr: usize, target: usize) void {
    const p: [*]volatile u8 = @ptrFromInt(addr);
    const rel: *align(1) volatile u32 = @ptrFromInt(addr + 1);
    rel.* = @truncate(target -% (addr + 5));
    p[0] = 0xe9;
}
pub inline fn bind(base: usize, comptime table: type, comptime name: []const u8, comptime function: anytype) void {
    redirect(base + @field(table, name), @intFromPtr(bridge(name, function)));
}

pub inline fn get(comptime T: type, address: usize) *align(1) T {
    return @ptrFromInt(address);
}
pub inline fn irqOff() usize {
    return asm volatile ("pushfq; popq %[old]; cli"
        : [old] "=r" (-> usize),
        :
        : "memory"
    );
}
pub inline fn restore(flags: usize) void {
    asm volatile ("pushq %[old]; popfq"
        :
        : [old] "r" (flags),
        : "memory", "cc"
    );
}
pub inline fn out(port: u16, val: u8) void {
    asm volatile ("outb %%al, %%dx"
        :
        : [val] "{al}" (val),
          [port] "{dx}" (port),
        : "memory"
    );
}

// A HolyC callee may also clobber RBX. Use a proper frame for stack walks.
pub extern fn call0(address: usize) usize;
pub extern fn call1(address: usize, a: usize) usize;
pub extern fn call2(address: usize, a: usize, b: usize) usize;
comptime {
    asm (".text; .global call0; call0: pushq %rbp; movq %rsp,%rbp; pushq %rbx; movq %rdi,%rax; callq *%rax; popq %rbx; popq %rbp; retq");
    asm (".text; .global call1; call1: pushq %rbp; movq %rsp,%rbp; pushq %rbx; pushq %rsi; callq *%rdi; popq %rbx; popq %rbp; retq");
    asm (".text; .global call2; call2: pushq %rbp; movq %rsp,%rbp; pushq %rbx; pushq %rdx; pushq %rsi; callq *%rdi; popq %rbx; popq %rbp; retq");
}
