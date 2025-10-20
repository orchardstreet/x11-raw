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
    mov [display_env_value], rax

    ; Check for valid hostname in DISPLAY environment variable name
    ; Display environment variable name has structure host:display[.screen]
    ; This program only works on localhost, so only accepted host values
    ; are nothing or 'localhost'
    cmp byte[rax], ':'
    je .hostname_validated ;not hostname, valid as localhost by default

    ;A hostname is present, check that it is 'localhost:', if not exit
    mov rsi, rax
    mov rdi, valid_localhost_hostname
    mov rcx, valid_localhost_hostname_len
    cld
    repe cmpsb
    jnz exit.failure
    add rax, valid_localhost_hostname_len
    dec rax ; More simple...  not adding branching to handle a single off by one
            ; we'll decrement back to ':' because of no increment on empty hostname

    .hostname_validated:

    ; Validate that there is a valid display number in $DISPLAY env after ':'
    ; Valid, for the purpose of this program means an ascii number up to
    ; 9 digits long (a bit shorter than ULLONG_MAX) because the user doesn't
    ; need any final billions of displays...
    inc rax ; Increment past ':' which we confirmed was there
    push rax
    mov rdi, rax
    call validate_display_number ; Returns number of digits in display number
                                 ; and returns -1 if invalid or above 9 digits
    pop rcx
    cmp rax, -1
    je exit.failure
    mov byte[display_number_digits], al

    ; Copy rax ascii digits from string at rcx to x11_socket_path_end
    ; ie for eg DISPLAY=:112, the 112 are copied to end of "/tmp/.X11-unix/X"
    mov rsi, rcx
    lea rdi, [sockaddr_un_custom_struc + sockaddr_un_custom.sun_path + sun_path_end_offset]
    mov rcx, rax
    cld
    rep movsb ; Copy string at rsi to rdi, using rcx bytes

    ; Get value of "XAUTHORITY" environment variable name, if any
    mov rdi, xauthority_env_name ; Pointer to "XAUTHORITY"
    mov rsi, XAUTHORITY_ENV_NAME_LEN ; Length of "XAUTHORITY"
    call getenv_custom
    cmp rax, 0 ; If getenv found no XAUTHORITY value, exit program
    je exit.failure
    cmp byte [rax], 0 ; If getenv XAUTHORITY value is empty, exit program
    je exit.failure

    ; Open up XAUTHORITY file and extract its contents in something to be passed to UNIX socket
    ; Open xauth file
    mov rdi, rax ;xauthority env value
    mov rax, SYS_OPEN
    mov rsi, O_RDONLY
    or rsi, O_CLOEXEC
    mov rdx, 0q666
    syscall
    cmp rax, 0
    jl exit.failure_custom
    ; rax is authfile fd now
    ; set fd_cloexec of autfile fd
    mov rdi, rax
    mov rax, SYS_FCNTL
    mov rsi, F_SETFD
    mov rdx, FD_CLOEXEC
    syscall
    cmp rax, 0
    jl exit.failure_custom

    ; UNIX socket for x11
    mov rax, SYS_SOCKET
    mov rdi, AF_UNIX
    mov rsi, SOCK_STREAM
    or rsi, O_CLOEXEC
    mov rdx, 0
    syscall
    cmp rax, 0
    jl exit.failure_custom
    mov dword[x11_unix_socket], eax

    ; Connect to the abstract x11 UNIX socket in /tmp/.X11-unix
    mov rdi, rax
    mov rax, SYS_CONNECT
    mov rsi, sockaddr_un_custom_struc
    lea rdx, [2 + sun_path_end_offset]
    movzx r11, byte[display_number_digits]
    add rdx, r11
    syscall
    cmp rax, 0
    jl exit.failure_custom

    ; Change x11_unix_socket to non-blocking
    mov rax, SYS_FCNTL
    mov edi, 18446744073709551611 ;TODO junk test command to make sure the upper part zeros out!
    mov edi, dword[x11_unix_socket]
    mov rsi, F_GETFL
    mov rdx, 0
    syscall
    cmp rax, 0
    jl exit.failure_custom
    mov rdx, rax
    or rdx, O_NONBLOCK
    mov rax, SYS_FCNTL
    ;mov edi, dword[x11_unix_socket]
    mov rsi, F_SETFL
    syscall
    cmp rax, 0
    jl exit.failure_custom
    ; TODO maybe, set FD CLOEXEC on unix socket as well

    ; Get data from xauthority (xauth) file
    ; Get family from xauth file
    mov rsi, xauth_custom_struc ;TODO change to LocalFamily or whatever the fuck
    call read_be_short
    ; Get address length and address from xauth file
    lea rsi, [xauth_custom_struc + xauth_custom.address_length]
    lea rdx, [xauth_custom_struc + xauth_custom.address]
    call read_xauth_counted_string
    ; Get number length and number from xauth file
    lea rsi, [xauth_custom_struc + xauth_custom.number_length]
    lea rdx, [xauth_custom_struc + xauth_custom.number]
    call read_xauth_counted_string
    ; Get name length and name from xauth file
    lea rsi, [xauth_custom_struc + xauth_custom.name_length]
    lea rdx, [xauth_custom_struc + xauth_custom.name]
    call read_xauth_counted_string
    ; Get data length and data from xauth file
    lea rsi, [xauth_custom_struc + xauth_custom.data_length]
    lea rdx, [xauth_custom_struc + xauth_custom.data]
    call read_xauth_counted_string

    ; TODO close xauthority file

    ; Check the type equals MIT-MAGIC-NUMBER and the address is from gethostname (hostnamebuf is max 256 bytes)
    ; otherwise TODO exit as error

exit: ; Exit entire program ---------------------------------------------------

    .success:
    mov rdi, SYS_EXIT_SUCCESS
    jmp .finish

    .failure:
    mov rdi, SYS_EXIT_FAILURE
    jmp .finish

    .failure_custom
    mov rdi, rax

    .finish:
    mov rax, SYS_EXIT
    syscall

; Subroutines -----------------------------------------------------------------

validate_display_number: ; Subroutine ------------------------------------------
; IN: rdi = string to validate as proper display number
; OUT rax = number of digits of valid display number or -1 if invalid
; 
; A valid display number can only be up to 9 digits. A display number must be
; present, even if 0. If a display number if 0 it cannot have any ascii
; digits follow directly afterward.
    xor rax, rax ; Digit counter
    cmp byte[rdi], '0'
    jne .iterate_rdi_loop

    ; Is zero, cannot be any ascii number afterward
    inc rax
    inc rdi
    cmp byte[rdi], '0'
    jl .valid
    cmp byte[rdi], '9'
    ja .valid
    jmp .invalid

    .iterate_rdi_loop:
        cmp byte[rdi], '0'
        jl .iterate_rdi_loop_end
        cmp byte[rdi], '9'
        ja .iterate_rdi_loop_end

        inc rax
        cmp rax, ULLONG_MAX_LEN ;(10)
        je .invalid ; Digits must be 9 or less

        inc rdi
        jmp .iterate_rdi_loop
    .iterate_rdi_loop_end:

        cmp rax, 0
        je .invalid ; No digits, invalid
        jmp .valid

        .invalid:
        mov rax, -1

        .valid:
        ret

getenv_custom: ; Subroutine ----------------------------------------------------
; getenv_custom -- Get an environment variable value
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

        ret

read_be_short: ; Subroutine-------------------------------------------------------------------
; read_be_short - Read a big endian number from a file using a file descriptor into memory
; Description:
; Reads a big endian number from a file into memory. We are concerned with the value, so 
; the endianness in memory will need to be swapped  from BE to LE, which x64 uses
;
; IN: RDI = file descriptor, RSI = address of 2 bytes to write to
; OUT: RAX = numberical value of number read
    mov rax, SYS_READ
    mov rdx, 2
    syscall
    cmp rax, 2
    jne exit.failure_custom
    xor rax, rax
    movbe ax, word[rsi]
    mov word[rsi], ax
    ret

read_counted_xauth_string ;Subroutine --------------------------------------------------------
; read_counted_xauth_string: Read two bytes of xauth length data from fd supplied to function
; then read that amount of bytes into the xauth buffer also supplied to the function
;
; IN: RDI = file descriptor, RSI = address of xauth length field, RDX, address of xauth buffer
    push rdx
    call read_be_short
    ; Read address based on address length (rax)
    mov rdx, rax
    cmp rdx, 200
    ja exit.failure ; Exit if cannot fit in buffer
    cmp rdx, 0 ; Skip reading if nothing to read TODO make sure struc members are initialized to 0
    jmp .empty
    mov rax, SYS_READ
    pop rsi ; Address of auth buffer
    syscall
    cmp rax, rdx
    jne exit.failure_custom
    .empty:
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
struc sockaddr_un_custom
    .sun_family: resw 1
    .sun_path: resb 108
endstruc

struc xauth_custom
    .family: resw 1
    .address_length: resw 1
    .address: resb 200
    alignb 2
    .number_length: resw 1
    .number: resb 200
    alignb 2
    .name_length: resw 1
    .name: resb 200
    alignb 2
    .data_length: resw 1
    .data: resb 200
endstruc

struc FILE_custom
    .flags: resd 1
    alignb 8
    .rpos: resq 1
    .rend: resq 1
    .close: resq 1
    .wend: resq 1
    .wpos: resq 1
    .mustbezero_1: resq 1
    .wbase: resq 1
    .read: resq 1
    .write: resq 1
    .seek: resq 1
    .buf: resq 1
    .buf_size: resq 1
    .prev: resq 1
    .next: resq 1
    alignb 2
    .fd: resd 1
    .pipe_pid: resd 1
    alignb 8
    .lockcount: resq 1
    alignb 2
    .mode: resd 1
    .lock: resd 1
    .lbf: resd 1
    alignb 8
    .cookie: resq 1
    .off: resq 1
    .getln_buf: resq 1
    .mustbezero_2: resq 1
    .shend: resq 1
    .shlim: resq 1
    .shcnt: resq 1
    .prev_locked: resq 1
    .next_locked: resq 1
    .locale: resq 1
    alignb 8
endstruc

section .bss ; Memory allocated on start------------------------------------
argc: resq 1
argv: resq 1
envp: resq 1
endptr: resq 1
display_env_value: resq 1
display_number: resq 1
x11_unix_socket: resd 1
display_number_digits: resb 1
alignb 4
FILE_custom_struc: resb FILE_custom_size
alignb 2
xauth_custom_struc: resb xauth_custom_size


section .data ; Data on disk-------------------------------------------------
AF_UNIX: equ 1
SOCK_STREAM: equ 1
ULLONG_MAX_LEN: equ 10
display_env_name: db "DISPLAY",0
display_env_name_len: equ $ - display_env_name - 1
xauthority_env_name: db "XAUTHORITY",0
XAUTHORITY_ENV_NAME_LEN: equ $ - xauthority_env_name - 1
x11_socket_path: db 0,"/tmp/.X11-unix/X"
x11_socket_path_end: times ULLONG_MAX_LEN db 0
valid_localhost_hostname: db "localhost:", 0
valid_localhost_hostname_len: equ $ - valid_localhost_hostname - 1
alignb 2
sockaddr_un_custom_struc:
    istruc sockaddr_un_custom
        at .sun_family, dw AF_UNIX
        at .sun_path, db 0,"/tmp/.X11-unix/X" ; TODO make sure end of this is initialized to 0
    iend
test_data: db "endofstruc"
sun_path_end_offset: equ 17
; Syscall constants ---------------------------------------
SYS_EXIT: equ 60
SYS_EXIT_SUCCESS: equ 0
SYS_EXIT_FAILURE: equ 1

SYS_SOCKET: equ 41 ;rdi (family), rsi (type), rdx(protocol)

SYS_CONNECT: equ 42 ;rdi (fd), rsi (struct sockaddr *uservaddr_) rdx(addrlen)

SYS_FCNTL: equ 72 ;rdi (fd), rsi (unsigned int cmd), rdx(unsigned long arg)
F_SETFD: equ 2
F_GETFL: equ 3
F_SETFL: equ 4
O_NONBLOCK: equ 2048
O_CLOEXEC: equ 524288
FD_CLOEXEC: equ 1

SYS_OPEN: equ 2 ;rdi (const char *filename), rsi (int flags), rdx(int mode)
O_RDONLY: equ 0

SYS_READ: equ 0


; Misc constants -----------------------------------------
ARGC_MAX_CUSTOM: equ 2000000
UINT64_MAX: equ 0xFFFFFFFFFFFFFFFF

