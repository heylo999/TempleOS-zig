; Preserve BootDVD.HC through the final POP DS, including its BIOS calls,
; progress arithmetic, CPUID check, messages and kernel-sector realignment.
bits 16
org 0
incbin "reference/TempleOS.ISO",21*2048,0x1ba

; DS=9660h. Use the ISO system area for the two freestanding link units.
; Read one 2 KiB sector at a time as in BDVD_MAIN. Nothing is printed here.
    pusha
    push es
    mov cx,15
.read:
    push cx
    mov si,packet
    mov word [si+2],1
    mov dl,[0x35]
    mov ah,0x42
    int 0x13
    pop cx
    jc .original
    add word [packet+6],128
    inc word [packet+8]
    loop .read

; KStart32 has loaded flat data selectors and established the bootstrap
; stack. Enter the Zig relocation code using the original flat CS selector.
    mov ax,0x7c0
    mov es,ax
    mov byte [es:0x233b],0xea
    mov dword [es:0x233c],0x40000
    mov word [es:0x2340],0x30
.original:
    pop es
    popa
; Original register handoff into the CBinFile jump.
incbin "reference/TempleOS.ISO",21*2048+0x1ba,0x17
align 16,db 0
packet: db 16,0
        dw 1,0,0x4000
        dq 1
times 2048-($-$$) db 0
