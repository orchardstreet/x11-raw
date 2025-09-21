; Debugging tips:
; ctrl+l to compile and debug, ctrl+b up or down to move btw debugger and here
; x/5xb $reg - get memory referenced by register
; info address label -> x/5xb address - get memory at label
;
; ============================================================================
; XTilemapTown -- A client for the Tilemap Town metaverse, displayed using X
; Copyright (C) 2025 William Lupinacci
;
; This file is part of XTilemapTown and is part of the public domain
;
; ============================================================================

BITS 64
global _start

section .text


; Misc constants-------------------------------------------------------------
%define SYSCALL_EXIT 60
%define SYSCALL_EXIT_SUCCESS 0
%define SYSCALL_EXIT_FAILURE 1
%define ARGC_MAX_CUSTOM 2000000
%define UINT64_MAX 0xFFFFFFFFFFFFFFFF

_start: ; Start of program----------------------------------------------------

    nop ; For debugger
    nop

    ; Get number of program arguments (argc)
    mov rax, qword [rsp]
    cmp rax, 0
    je exit.failure
    cmp rax, ARGC_MAX_CUSTOM
    ja exit.failure
    mov qword [argc], rax

    ; Get array of environment variable strings (envp)
    lea rax, qword [rsp + rax * 8 + 16]
    cmp qword [rax], 0 ; Check if any envp string actually exist
    je exit.failure ; If none exist, exit because we need a couple
    mov qword [envp], rax

    ; Get array of program start arg strings (argv)
    lea rcx, qword [rsp + 8]
    mov qword [argv], rcx

    ; Get value of "DISPLAY" environment variable name, if any
    mov rdi, display_env_name ; Pointer to "DISPLAY"
    mov rsi, display_env_name_len ; Length of "DISPLAY"
    call getenv_custom
    cmp rax, 0 ; If getenv found no DISPLAY value, exit program
    je exit.failure
    cmp byte[rax], ':'
    jne exit.failure
    mov [display_env_value], rax

    ; Get display number from display env value
    inc rax ; Move past ':' which we confirmed was there
    mov rdi, rax ; Prepare call to strtoull_custom
    mov rsi, endptr
    mov rcx, rax
    push rcx
    call strtoull_custom
    pop rcx
    cmp rcx, [endptr]
    je exit.failure ; No valid number in display env value, exit
    cmp rax, UINT64_MAX
    je exit.failure ; Display number too large, exit
    mov [display_number], rax

    ; Get value of "XAUTHORITY" environment variable name, if any
    mov rdi, xauthority_env_name ; Pointer to "XAUTHORITY"
    mov rsi, XAUTHORITY_ENV_NAME_LEN ; Length of "XAUTHORITY"
    call getenv_custom
    cmp rax, 0 ; If getenv found no XAUTHORITY value, exit program
    je exit.failure
    cmp byte [rax], 0 ; If getenv XAUTHORITY value is empty, exit program
    je exit.failure
    mov [xauthority_env_value], rax


exit: ; Exit entire program ---------------------------------------------------

    .success:
    mov rdi, SYSCALL_EXIT_SUCCESS
    jmp .finish

    .failure:
    mov rdi, SYSCALL_EXIT_FAILURE

    .finish:
    mov rax, SYSCALL_EXIT
    syscall

; Subroutines -----------------------------------------------------------------

getenv_custom: ; Subroutine ----------------------------------------------------
; getenv_custom -- Get an environment variable value
;
; Description: Return the address of an environment variable value string 
; in envp given a corresponding environment variable name passed to the 
; subroutine
;
; envp array looks like this ["env_name=env_value","env_name=env_value", ...]
; e.g. ["DISPLAY=:0","XAUTHORITY=~/.xauthority", ...]
;
; IN: rdi = Env name, rsi = Env name length excluding null character	
; OUT: rax = Address of environment variable value string on success
; and 0 on failure

    cmp rsi, 0
    je .env_name_not_found

    mov r8, rdi ; Store first arg in r8 because cmps overwrites rdi
    mov r9, rsi ; Stores second arg in r9 because cmps overwrite rsi
    mov rdx, qword [envp] ; Put array of env strings in rdx

    ; LOOP: Iterate through envp string array to find a matching env name
    .env_iter_loop:

        mov rsi, qword [rdx] ; Put latest env string in second arg to cmps
        cmp rsi, 0 ; Check if end of envp string array
        je .env_name_not_found

        ; Check if passed env name string in r8 matches envp element
        ; in rdx with a 'repe cmps' based strncmp_custom
        mov rcx, r9 ; Put length of env string in cmps counter
        mov rdi, r8 ; Put passed env name string in first arg to cmps
        cld ;Set DF in EFLAGS to 0 so repe cmps iterates forward
        repe cmpsb 

        jnz .string_not_match 
        cmp byte [rsi], '=' ; String matched, check for equal sign
        je .env_name_found  ; Equal sign found

        .string_not_match:
        ; Iterate env string address array pointer
        add rdx, 8
        jmp .env_iter_loop ; Keep looping until match or end of array

    .env_name_found:
        inc rsi ;move rsi past '='
        mov rax, rsi
        ; Success!, rax now contains the env value for the 
        ; passed env label
        ret
    .env_name_not_found:
        mov rax, 0 ; Failure, return value of 0

        ret

strtoull_custom: ; Subroutine------------------------------------------------------------------
; strtoull_custom - Converts string at address in RDI to an unsigned 64-bit number.
;
; Description: A double pointer passed via RSI to the string passed via RDI is used to return 
; the address of the first non-ascii-number byte to the callee. If no conversion occurred, the 
; address after a single dereference of the double pointer is the same address as 
; the start of the string originally passed via RDI. Returns UINT64_MAX if an overflow occurs.
;
; IN: RDI = pointer to string to convert, RSI = double pointer to end of converted string
; OUT: RAX = converted unsigned long long (64-bit) number, or UINT64_MAX if overflow
; 
; Notes: String passed through RDI should be null character terminated.
; Remember to push any non-volatile registers if used.  This is a simple leaf function 
; probably so no locals or stack nonsense needed.

    ; Init registers
    mov r8, rdi ;r8 to browse rdi
    xor rax, rax ;0 out return value
    mov qword[rsi], rdi

    ; LOOP: Iterate r8 until byte[r8] is not an ascii number
    .strtoull_scan_ascii_numbers_loop:
        cmp byte[r8], '0' ;Are we an ascii number?, if not exit loop
        jl .strtoull_scan_ascii_numbers_loop_end
        cmp byte[r8], '9'
        ja .strtoull_scan_ascii_numbers_loop_end
        inc r8
        jmp .strtoull_scan_ascii_numbers_loop
    .strtoull_scan_ascii_numbers_loop_end:
    
    ; We were increasing r8 by each valid ascii number, if it equals
    ; the initial string address, then nothing to convert, 
    ; RSI doesn't need changing, and ret function
    cmp r8, rdi 
    je .end_func

    ; Save first invalid character address at [RSI] for callee
    mov qword [rsi], r8
    dec r8 ;move r8 to last valid character in string

    ; LOOP: Iterate ascii number from right to left using r8
    ; final result is stored in r9.  Each loop we do
    ; r9 = byte[r8] * r10 + r9
    ; r10 starts at 1 and is multiple by 10 each time using r11 
    ; r11 is a constant 10
    xor r9, r9
    mov r10, 1
    mov r11, 10
    .strtoull_convert_loop:
        movzx rax, byte[r8]
        and rax, 0x0F ; Magic, convert ascii number to number
        mul r10 ; This overflows on OF set
        jo .overflow
        add r9, rax
        jc .overflow ; Add overflows on CF set
        cmp rdi, r8
        je .strtoull_convert_loop_end 
        mov rax, r10
        mul r11 ; This overflows on OF set
        jo .overflow
        mov r10, rax
        dec r8
        jmp .strtoull_convert_loop

    .strtoull_convert_loop_end:
    mov rax, r9
    jmp .end_func

    .overflow:
    mov rax, UINT64_MAX

    .end_func:
    ret


section .bss ; Memory allocated on start------------------------------------
argc: resq 1
argv: resq 1
envp: resq 1
endptr: resq 1
display_env_value: resq 1
xauthority_env_value: resq 1
display_number: resq 1

section .data ; Data on disk----------------=--------------------------------
display_env_name: db "DISPLAY",0
display_env_name_len: equ $ - display_env_name - 1
xauthority_env_name: db "XAUTHORITY",0
XAUTHORITY_ENV_NAME_LEN: equ $ - xauthority_env_name - 1

