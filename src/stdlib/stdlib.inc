%ifndef STDLIB_INCLUDE
%define STDLIB_INCLUDE

%include "src/stdlib/syscalls-linux.mac"

; TODO Return no value exists for key given to getenv with '=' in it
; illegal key, prevents reading past key on user supplied keys
section .text

init_stdlib: ; Subroutine ---------------------------------
; IN = rdi, initial program rsp value
; OUT = rax, 0 on success, -1 on failure
; Sets argc, argv, and envp global variables

    ; Get number of program arguments (argc)
    mov rax, qword [rdi]
    cmp rax, ARGC_MAX_CUSTOM
    jna .save_argc
    mov rax, -1
    jmp .end

    .save_argc:
    mov qword [argc], rax

    ; Get array of environment variable strings (envp)
    lea rax, qword [rdi + rax * 8 + 16]
    mov qword [envp], rax

    ; Get array of program start arg strings (argv)
    lea rcx, qword [rdi + 8]
    mov qword [argv], rcx

    mov rax, 0

    .end:
    ret

strlen_fast_dirty: ; Subroutine --------------------------------------
; IN: rcx, string to count
; OUT; rax, address of string, or 0 if not found
    push rbx ; ebx must be saved
    mov r8, 0xFFFFFFFFFFFFFFFF
    mov r9, 0x0101010101010101
    mov rax, rdi ; copy pointer
    mov rcx, rdi
    and rcx, 7 ; lower 3 bits, check alignment
    jz .inside_loop ; s is aligned by 8. Go to loop
    and rax, -8 ; align pointer by 8
    mov rbx, [rax] ; read from preceding boundary
    shl rcx, 3 ; *8 = displacement in bits
    mov rdx, -1
    shl rdx, cl ; make byte mask
    not rdx ; mask = 0FFH for false bytes
    or rbx, rdx ; mask out false bytes
    ; check first four bytes for zero
    mov rcx, rbx
    sub rcx, r9
    not rbx ; invert all bytes
    and rcx, rbx ; and these two
    and rcx, r8
    jnz .zero_found ; zero-byte found
    ; Main loop, read 8 bytes aligned
    .loop_until_zero_found: 
        add rax, 8 ; increment pointer
    .inside_loop: 
        mov rbx, [rax] ; read 8 bytes of string
        mov rcx, rbx
        sub rcx, r9
        not rbx ; invert all bytes
        and rcx, rbx ; and these two
        and rcx, r8 ; test all sign bits
        jz .loop_until_zero_found ; no zero bytes, continue loop
    .zero_found: 
        bsf rcx, rcx ; find right-most 1-bit
        shr rcx, 3 ; divide by 8 = byte index
        sub rax, rdi ; subtract start address
        add rax, rcx ; add index to byte
        pop rbx ; restore ebx
    ret ; return value in eax



strchr: ; Subroutine ----------------------------------------------------
; IN: rdi = the string to scan, rsi = the character to scan for
; OUT: rax = The address of the character if found, or 0 if not found
; Scans the input string for a specified character up until a null character is
; found
xor rax, rax
.scan_loop:
cmp byte[rdi], 0
je .end
cmp byte[rdi], sil
je .found
inc rdi
jmp .scan_loop

.found:
mov rax, rdi 

.end:
ret


getenv: ; Subroutine ----------------------------------------------------
; getenv -- Get an environment variable value
;
; Description: Return the address of an environment variable value string 
; in envp given a corresponding environment variable name passed to the ; subroutine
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

    .end:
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

    xor rax, rax ;holds result
    mov r8, 10 ;what to divide result by each iteration (10)

    ; LOOP: Iterate rdi until byte[rdi] is not an ascii number
    ; and convert as we go
    .strtoull_convert_loop:
        movzx rcx, byte[rdi]
        cmp rcx, '0' ; Are we an ascii number?
        jl .end_func
        cmp rcx, '9'
        ja .end_func ; If so, end
        ; Add each ascii number, rax = rax * 10 + (byte[rdi] & 0x0f)
        mul r8
        jo .overflow
        and rcx, 0x0F ; Magic, convert ascii number to number
        add rax, rcx
        jc .overflow
        inc rdi
        jmp .strtoull_convert_loop

    .overflow:
        mov rax, UINT64_MAX
        .overflow_loop:
        inc rdi
        movzx rcx, byte[rdi]
        cmp rcx, '0' ;Are we an ascii number?
        jl .end_func
        cmp rcx, '9'
        ja .end_func
        jmp .overflow_loop

    .end_func:
        mov [rsi], rdi
        ret


; Structures ----------------------------------------------------------
struc stat
    .st_dev resq 1
    .st_ino resq 1
    .st_nlink resq 1
    .st_mode resd 1
    .st_uid resd 1
    .st_gid resd 1
    .__pad0 resd 1
    .st_rdev resq 1
    .st_size resq 1
    .st_blksize resq 1
    .st_blocks resq 1
    .st_atime_sec resq 1
    .st_atime_nsec resq 1
    .st_mtime_sec resq 1
    .st_mtime_nsec resq 1
    .st_ctime_sec resq 1
    .st_ctime_nsec resq 1
    .__unused resb 3
    alignb 8
endstruc

struc sockaddr_un
    .sun_family: resw 1
    .sun_path: resb 108
    alignb 2
endstruc

section .bss ; Memory allocated on start------------------------------------
argc: resq 1
argv: resq 1
envp: resq 1

; Misc constants -----------------------------------------
ARGC_MAX_CUSTOM: equ 2000000
UINT64_MAX: equ 0xFFFFFFFFFFFFFFFF

%endif

