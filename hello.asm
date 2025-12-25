; Netstat  — Right-side panel + Cairo + PangoCairo + 1Hz netstat
;
; Build:
;   sudo apt install nasm gcc libx11-dev libcairo2-dev libpango1.0-dev net-tools
;   gcc -c xshim.c -o xshim.o
;   nasm -f elf64 hello.asm -o hello.o
;   gcc -no-pie hello.o xshim.o -o hello $(pkg-config --libs pangocairo cairo) -lX11
; Run:
;   ./hello
;
default rel
global main

; -------------------------
; Xlib
; -------------------------
extern XOpenDisplay
extern XDefaultScreen
extern XRootWindow
extern XCreateSimpleWindow
extern XSelectInput
extern XMapWindow
extern XNextEvent
extern XPending
extern XStoreName
extern XFlush
extern XDefaultVisual
extern XDisplayWidth
extern XDisplayHeight
extern exit

; -------------------------
; libc timing
; -------------------------
extern clock_gettime
extern nanosleep

; -------------------------
; C shim
; -------------------------
extern shim_get_window_size
extern shim_query_pointer
extern shim_netstat

; -------------------------
; Cairo
; -------------------------
extern cairo_xlib_surface_create
extern cairo_xlib_surface_set_size
extern cairo_create
extern cairo_destroy
extern cairo_surface_destroy
extern cairo_set_source_rgb
extern cairo_paint
extern cairo_move_to

; -------------------------
; PangoCairo / Pango
; -------------------------
extern pango_cairo_create_layout
extern pango_cairo_show_layout
extern pango_layout_set_text
extern pango_layout_set_width
extern pango_font_description_from_string
extern pango_layout_set_font_description
extern pango_font_description_free

; -------------------------
; X11 constants
; -------------------------
%define KeyPress            2
%define ButtonPress         4
%define MotionNotify        6
%define Expose             12
%define ConfigureNotify    22

%define KeyPressMask           0x00000001
%define ButtonPressMask        0x00000004
%define PointerMotionMask      0x00000040
%define ExposureMask           0x00008000
%define StructureNotifyMask    0x00020000

%define CLOCK_MONOTONIC 1

SECTION .rodata
dq_0   dq 0.0
dq_1   dq 1.0
dq_30  dq 30.0
dq_60  dq 60.0
dq_110 dq 110.0
dq_150 dq 150.0

SECTION .data
wintitle db "Netstat Panel", 0

; UTF-8 header line
header db "Netstat (updates 1s) — click toggles header; any key exits", 0

; Keep font / size as-is
fontdesc_str db "DejaVu Sans Bold 16", 0

coords_prefix db "x=", 0
coords_mid    db "  y=", 0

SECTION .bss
event   resb 192

dpy     resq 1
win     resq 1
screen  resd 1
visual  resq 1

w_width   resd 1
w_height  resd 1
mouse_x   resd 1
mouse_y   resd 1
toggle    resd 1

cairo_surface  resq 1
cairo_ctx      resq 1
pango_layout   resq 1
pango_fontdesc resq 1

buf_x   resb 16
buf_y   resb 16

; netstat output buffer
netbuf  resb 16384

; timespec { tv_sec(qword), tv_nsec(qword) }
ts_now   resq 2
ts_next  resq 2
ts_sleep resq 2

SECTION .text

; ------------------------------------------------------------
; u32_to_dec: EDI -> decimal string at RSI (NUL terminated)
; leaf function (no calls)
; ------------------------------------------------------------
u32_to_dec:
    mov eax, edi
    test eax, eax
    jnz .conv
    mov byte [rsi], '0'
    mov byte [rsi+1], 0
    ret
.conv:
    lea r8, [rsi+15]
    mov byte [r8], 0
    dec r8
    mov ebx, 10
.loop:
    xor edx, edx
    div ebx
    add dl, '0'
    mov [r8], dl
    dec r8
    test eax, eax
    jnz .loop
    inc r8
    xor ecx, ecx
.copy:
    mov al, [r8+rcx]
    mov [rsi+rcx], al
    test al, al
    jz .done
    inc rcx
    jmp .copy
.done:
    ret

; ------------------------------------------------------------
; update_window_size: uses shim_get_window_size
; ------------------------------------------------------------
update_window_size:
    sub rsp, 8
    mov rdi, [dpy]
    mov rsi, [win]
    lea rdx, [w_width]
    lea rcx, [w_height]
    call shim_get_window_size
    add rsp, 8
    ret

; ------------------------------------------------------------
; update_mouse_coords: uses shim_query_pointer
; ------------------------------------------------------------
update_mouse_coords:
    sub rsp, 8
    mov rdi, [dpy]
    mov rsi, [win]
    lea rdx, [mouse_x]
    lea rcx, [mouse_y]
    call shim_query_pointer
    add rsp, 8
    ret

; ------------------------------------------------------------
; fetch_netstat: fills netbuf via shim_netstat
; ------------------------------------------------------------
fetch_netstat:
    sub rsp, 8
    lea rdi, [netbuf]
    mov esi, 16384
    call shim_netstat
    add rsp, 8
    ret

; ------------------------------------------------------------
; create cairo/pango objects
; ------------------------------------------------------------
create_cairo_objects:
    sub rsp, 8

    ; cairo_surface = cairo_xlib_surface_create(dpy, win, visual, w, h)
    mov rdi, [dpy]
    mov rsi, [win]
    mov rdx, [visual]
    mov ecx, [w_width]
    mov r8d, [w_height]
    call cairo_xlib_surface_create
    mov [cairo_surface], rax

    ; cairo_ctx = cairo_create(surface)
    mov rdi, rax
    call cairo_create
    mov [cairo_ctx], rax

    ; pango_layout = pango_cairo_create_layout(cr)
    mov rdi, [cairo_ctx]
    call pango_cairo_create_layout
    mov [pango_layout], rax

    ; fontdesc = pango_font_description_from_string(...)
    lea rdi, [fontdesc_str]
    call pango_font_description_from_string
    mov [pango_fontdesc], rax

    ; pango_layout_set_font_description(layout, desc)
    mov rdi, [pango_layout]
    mov rsi, [pango_fontdesc]
    call pango_layout_set_font_description

    ; set layout width to window width (Pango units = px * 1024)
    mov eax, [w_width]
    imul eax, eax, 1024
    mov rdi, [pango_layout]
    mov esi, eax
    call pango_layout_set_width

    add rsp, 8
    ret

destroy_cairo_objects:
    sub rsp, 8

    mov rax, [pango_fontdesc]
    test rax, rax
    jz .skip_font
    mov rdi, rax
    call pango_font_description_free
    mov qword [pango_fontdesc], 0
.skip_font:

    mov rax, [cairo_ctx]
    test rax, rax
    jz .skip_cr
    mov rdi, rax
    call cairo_destroy
    mov qword [cairo_ctx], 0
.skip_cr:

    mov rax, [cairo_surface]
    test rax, rax
    jz .done
    mov rdi, rax
    call cairo_surface_destroy
    mov qword [cairo_surface], 0
.done:
    add rsp, 8
    ret

; ------------------------------------------------------------
; time_due: returns AL=1 if ts_now >= ts_next else AL=0
; ------------------------------------------------------------
time_due:
    mov rax, [ts_now + 0]
    mov rdx, [ts_next + 0]
    cmp rax, rdx
    ja  .yes
    jb  .no
    mov rax, [ts_now + 8]
    mov rdx, [ts_next + 8]
    cmp rax, rdx
    jae .yes
.no:
    xor eax, eax
    ret
.yes:
    mov eax, 1
    ret

; ts_next = ts_now + 1s
set_next_plus_1s:
    mov rax, [ts_now + 0]
    inc rax
    mov [ts_next + 0], rax
    mov rax, [ts_now + 8]
    mov [ts_next + 8], rax
    ret

; ------------------------------------------------------------
; sync_pango_width: call after resize so wrapping matches new width
; ------------------------------------------------------------
sync_pango_width:
    sub rsp, 8
    mov eax, [w_width]
    imul eax, eax, 1024
    mov rdi, [pango_layout]
    mov esi, eax
    call pango_layout_set_width
    add rsp, 8
    ret

; ------------------------------------------------------------
; draw_frame: background black + green text; shows header/coords/netstat
; ------------------------------------------------------------
draw_frame:
    sub rsp, 8

    ; keep cairo surface size in sync
    mov rdi, [cairo_surface]
    mov esi, [w_width]
    mov edx, [w_height]
    call cairo_xlib_surface_set_size

    ; background black
    mov rdi, [cairo_ctx]
    xorpd xmm0, xmm0
    xorpd xmm1, xmm1
    xorpd xmm2, xmm2
    call cairo_set_source_rgb

    mov rdi, [cairo_ctx]
    call cairo_paint

    ; green (0,1,0)
    mov rdi, [cairo_ctx]
    xorpd xmm0, xmm0
    movsd xmm1, [rel dq_1]
    xorpd xmm2, xmm2
    call cairo_set_source_rgb

    ; header at (30,60)
    mov rdi, [cairo_ctx]
    movsd xmm0, [rel dq_30]
    movsd xmm1, [rel dq_60]
    call cairo_move_to

    cmp dword [toggle], 0
    jne .show_only_net
    lea rsi, [header]
    jmp .set_hdr
.show_only_net:
    lea rsi, [netbuf]
.set_hdr:
    mov rdi, [pango_layout]
    mov edx, -1
    call pango_layout_set_text
    mov rdi, [cairo_ctx]
    mov rsi, [pango_layout]
    call pango_cairo_show_layout

    ; coords line at (30,110)
    mov rdi, [cairo_ctx]
    movsd xmm0, [rel dq_30]
    movsd xmm1, [rel dq_110]
    call cairo_move_to

    mov edi, [mouse_x]
    lea rsi, [buf_x]
    call u32_to_dec
    mov edi, [mouse_y]
    lea rsi, [buf_y]
    call u32_to_dec

    ; render "x="
    mov rdi, [pango_layout]
    lea rsi, [coords_prefix]
    mov edx, -1
    call pango_layout_set_text
    mov rdi, [cairo_ctx]
    mov rsi, [pango_layout]
    call pango_cairo_show_layout

    ; render x
    mov rdi, [pango_layout]
    lea rsi, [buf_x]
    mov edx, -1
    call pango_layout_set_text
    mov rdi, [cairo_ctx]
    mov rsi, [pango_layout]
    call pango_cairo_show_layout

    ; render "  y="
    mov rdi, [pango_layout]
    lea rsi, [coords_mid]
    mov edx, -1
    call pango_layout_set_text
    mov rdi, [cairo_ctx]
    mov rsi, [pango_layout]
    call pango_cairo_show_layout

    ; render y
    mov rdi, [pango_layout]
    lea rsi, [buf_y]
    mov edx, -1
    call pango_layout_set_text
    mov rdi, [cairo_ctx]
    mov rsi, [pango_layout]
    call pango_cairo_show_layout

    ; netstat block at (30,150) only if toggle==0
    cmp dword [toggle], 0
    jne .done

    mov rdi, [cairo_ctx]
    movsd xmm0, [rel dq_30]
    movsd xmm1, [rel dq_150]
    call cairo_move_to

    mov rdi, [pango_layout]
    lea rsi, [netbuf]
    mov edx, -1
    call pango_layout_set_text
    mov rdi, [cairo_ctx]
    mov rsi, [pango_layout]
    call pango_cairo_show_layout

.done:
    mov rdi, [dpy]
    call XFlush

    add rsp, 8
    ret

; ------------------------------------------------------------
; main
; ------------------------------------------------------------
main:
    sub rsp, 8     ; align stack for calls

    ; open display
    xor rdi, rdi
    call XOpenDisplay
    test rax, rax
    jz .quit
    mov [dpy], rax

    ; screen
    mov rdi, [dpy]
    call XDefaultScreen
    mov [screen], eax

    ; visual
    mov rdi, [dpy]
    mov esi, [screen]
    call XDefaultVisual
    mov [visual], rax

    ; screen_w
    mov rdi, [dpy]
    mov esi, [screen]
    call XDisplayWidth
    mov ebx, eax               ; EBX = screen_w

    ; win_w = screen_w / 4
    mov eax, ebx
    shr eax, 2
    mov [w_width], eax

    ; screen_h
    mov rdi, [dpy]
    mov esi, [screen]
    call XDisplayHeight
    mov [w_height], eax        ; full height

    ; root
    mov rdi, [dpy]
    mov esi, [screen]
    call XRootWindow
    mov r15, rax

    ; x = screen_w - win_w ; y = 0
    mov eax, ebx
    sub eax, [w_width]
    mov edx, eax               ; x
    xor ecx, ecx               ; y = 0

    ; XCreateSimpleWindow(dpy, root, x, y, w, h, border_w, border, bg)
    mov rdi, [dpy]
    mov rsi, r15
    mov r8d, [w_width]
    mov r9d, [w_height]

    sub rsp, 32
    mov dword [rsp+0], 1
    mov qword [rsp+8],  0x202020
    mov qword [rsp+16], 0x000000
    call XCreateSimpleWindow
    add rsp, 32
    mov [win], rax

    ; title
    mov rdi, [dpy]
    mov rsi, [win]
    lea rdx, [wintitle]
    call XStoreName

    ; events
    mov rdi, [dpy]
    mov rsi, [win]
    mov edx, (ExposureMask | KeyPressMask | ButtonPressMask | PointerMotionMask | StructureNotifyMask)
    call XSelectInput

    ; map
    mov rdi, [dpy]
    mov rsi, [win]
    call XMapWindow

    ; init state
    mov dword [toggle], 0
    call update_mouse_coords
    call fetch_netstat
    call create_cairo_objects
    call draw_frame

    ; init timer: next = now + 1s
    lea rsi, [ts_now]
    mov edi, CLOCK_MONOTONIC
    call clock_gettime
    call set_next_plus_1s

.loop:
    ; pump pending X events
.evcheck:
    mov rdi, [dpy]
    call XPending
    test eax, eax
    jz .timecheck

    mov rdi, [dpy]
    lea rsi, [event]
    call XNextEvent

    mov eax, dword [event]
    cmp eax, KeyPress
    je .exit_now
    cmp eax, ButtonPress
    je .click
    cmp eax, MotionNotify
    je .motion
    cmp eax, Expose
    je .redraw
    cmp eax, ConfigureNotify
    je .redraw
    jmp .evcheck

.click:
    mov eax, [toggle]
    xor eax, 1
    mov [toggle], eax
    call draw_frame
    jmp .evcheck

.motion:
    call update_mouse_coords
    call draw_frame
    jmp .evcheck

.redraw:
    ; if WM resized window, update sizes safely and sync pango width
    call update_window_size
    call sync_pango_width
    call draw_frame
    jmp .evcheck

.timecheck:
    ; now?
    lea rsi, [ts_now]
    mov edi, CLOCK_MONOTONIC
    call clock_gettime

    call time_due
    test al, al
    jz .sleep

    ; 1Hz update: netstat + redraw
    call fetch_netstat
    call set_next_plus_1s
    call draw_frame

.sleep:
    ; sleep ~10ms to avoid busy-wait
    mov qword [ts_sleep + 0], 0
    mov qword [ts_sleep + 8], 10000000      ; 10ms
    lea rdi, [ts_sleep]
    xor rsi, rsi
    call nanosleep
    jmp .loop

.exit_now:
    call destroy_cairo_objects
    mov edi, 0
    call exit

.quit:
    mov edi, 1
    call exit

