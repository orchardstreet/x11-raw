; TODO abstract sockets start with @ not 0 !!!!!!!!!!!!!!!!!!!!! FIX TODO
; TODO if no screen speified, screen number is 0
; TODO align beginnnig of structures as largest elmement, and add buffer at end to align end at size of largest element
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

%include "src/syscalls-linux.mac"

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
    call getenv
    cmp rax, 0 ; If getenv found no DISPLAY value, exit program
    je exit.failure
    mov [display_env_value], rax

    ; Validate value of "DISPLAY" environment variable
    mov rdi, rax
    call get_properties_from_display_env

    cmp rax, UNIX_CONNECTION
    je .unix_connection
    ;call connect_via_tcp
    jmp exit.failure ; TCP not supported, TODO implement TCP connection
    jmp .connected_to_x11_server

    .unix_connection:
    ;call connect_via_unix

    .connected_to_x11_server:

    ; Get value of "XAUTHORITY" environment variable name, if any
    mov rdi, xauthority_env_name ; Pointer to "XAUTHORITY"
    mov rsi, XAUTHORITY_ENV_NAME_LEN ; Length of "XAUTHORITY"
    call getenv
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
    mov dword[xauth_file_fd], edi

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
   ; mov rdi, rax
   ; mov rax, SYS_CONNECT
   ; mov rsi, sockaddr_un_struc
   ; lea rdx, [2 + sun_path_end_offset]
   ; movzx r11, byte[display_number_digits]
   ; add rdx, r11
   ; syscall
   ; cmp rax, 0
   ; jl exit.failure_custom

    ; Change x11_unix_socket to non-blocking
    mov rax, SYS_FCNTL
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
    mov edi, dword[xauth_file_fd]
    mov rsi, xauth_struc ;TODO change to LocalFamily or whatever the fuck
    call read_be_short
    ; Get address length and address from xauth file
    lea rsi, [xauth_struc + xauth.address_length]
    lea rdx, [xauth_struc + xauth.address]
    call read_counted_xauth_string
    ; Get number length and number from xauth file
    lea rsi, [xauth_struc + xauth.number_length]
    lea rdx, [xauth_struc + xauth.number]
    call read_counted_xauth_string
    ; Get name length and name from xauth file
    lea rsi, [xauth_struc + xauth.name_length]
    lea rdx, [xauth_struc + xauth.name]
    call read_counted_xauth_string
    ; Get data length and data from xauth file
    lea rsi, [xauth_struc + xauth.data_length]
    lea rdx, [xauth_struc + xauth.data]
    call read_counted_xauth_string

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

    .failure_custom:
    mov rdi, rax

    .finish:
    mov rax, SYS_EXIT
    syscall

; Subroutines ------------------------------------------------------------------

get_properties_from_display_env: ; Subroutine ----------------------------------
; IN: rdi = string of DISPLAY env value
; OUT: rax = either one of the following macros: UNIX_CONNECTION
; or TCP_CONNECTION, indiciating the type of connection the display env is 
; requesting.
;
; Description: Validates DISPLAY env value, else exists as failure. 
; `x11_display number`, `x11_screen_number`, and `x11_protocol` all default to 
; ascii string 0 but may be changed in this function
; `x11_unix_socket_path` is set to either `unix_base` or a custom path from 
; DISPLAY env

; Display number and screen number are implicitly set to 0, unless changed

mov r8, rdi
mov rax, UNIX_CONNECTION

; Check for unix path specified
; Path structure for unix path specified is as follows:
; [unix:]/path[.screen]
cmp byte[rdi], '/'
je .unix_path_specified
mov rsi, unix_and_colon
mov rcx, unix_and_colon_len
cld
rep cmpsb
jnz .unix_path_not_specified ; If does not start with '/' or 'unix:', xlib treats 
                             ; this as unix path not specified, else specified
add rdi, unix_and_colon_len ; Skip past 'unix:'

.unix_path_specified:
    ; stat the path ; TODO stat path size limit??
    mov rax, SYS_STAT
    mov rsi, stat_struc
    syscall
    cmp rax, 0
    je .path_found
    ; Path was not found, if error other than file/dir does not exist, exit
    ; as failure.
    ; Otherwise 0 out the dot in path in case it was specifying a screen number 
    ; and stat the path again to see if the path is found, if not found yet again
    ; then exit as failure
    cmp rax, ENOENT
    je .file_not_found
    cmp rax, ENOTDIR
    je .file_not_found
    jmp exit.failure_custom ; Stat failed for reason other than file/dir not found
                            ; exit as failure
    .file_not_found:
        ; Search for dot, 0 it and stat again
        mov rsi, '.'
        call strchr
        cmp rax, 0
        je exit.failure
        mov byte[rax], 0

        ; Is there a valid screen number here?
        inc rax
        mov qword[x11_screen_number], rax ; Save in case it is
        mov rdi, rax
        call validate_display_or_screen_number
        cmp rax, -1
        je exit.failure
        ; Yes, screen number is valid! :)
        ; Is number null terminated?, if not exit
        mov rdi, r8
        add rdi, rax
        cmp byte[rdi], 0
        jne exit.failure 
        ; Yes, path ends when it should, ie number is null terminated

        mov rdi, r8 ; now we are trying to stat again what is at rdi
        mov rax, SYS_STAT
        mov rsi, stat_struc
        syscall
        cmp rax, 0
        jne exit.failure_custom
        ; Path was found! :)

    .path_found:
    mov qword[x11_unix_socket_path], rdi 
    mov rax, UNIX_CONNECTION
    ; screen and display are implicitly set to 0, else screen set before
    jmp .end


.unix_path_not_specified:
; Structure for unix path not specified is as follows:
; [protocol /][domain]:disp_number[.screen]
; Check for slash (text before slash is protocol), if text before slash 
; is reads unix, ignore,
; else 0 out slash and  save the protocol, skip past slash and 
; check for domain, if a domain exists, and is unix, ignore, else
; save domain. Skip past the colon, which *must* exist, and then
; save disp_number, and then save sceen number.
; If protocol and domain were not set, then move TCP_CONNECTION to rax at end
mov r9, r8 ; to browse path with
mov rdi, r8
mov rsi, '/'
call strchr
cmp rax, 0
je .get_domain 
mov byte[rax], 0 ; 0 out slash
inc rax ; move past slash
mov r9, rax ; save position past slash

mov rdi, r8
mov rsi, unix_and_slash
mov rcx, unix_and_slash_len
cld
rep cmpsb
jz .get_domain ; If protocol is 'unix/', ignore
mov qword[x11_protocol], r8 ; Save protocol

je .get_domain ; we are at either start of path or one past slash
mov rdi, r9
mov rsi, ':'
call strchr
cmp rax, 0
je exit.failure
mov byte[rax], 0
;TODO finish
;cmp

.get_domain:

.no_protocol:

mov qword[x11_unix_socket_path], x11_path_unix_base 

.end:
ret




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

validate_display_or_screen_number: ; Subroutine --------------------------------
; IN: rdi = string to validate as proper display or screen number
; OUT rax = number of digits of valid display number or -1 if invalid or no
; digits prsent
; 
; A valid display/screen number can only be up to 9 digits. If a 
; display/screen number is 0 it cannot have any ascii digits follow directly 
; afterward.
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

read_counted_xauth_string: ;Subroutine --------------------------------------------------------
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
    je .empty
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

struc xauth
    .family: resw 1
    .address_length: resw 1
    .address: resb 200
    .number_length: resw 1
    .number: resb 200
    .name_length: resw 1
    .name: resb 200
    .data_length: resw 1
    .data: resb 200
    alignb 2
endstruc

section .bss ; Memory allocated on start------------------------------------
argc: resq 1
argv: resq 1
envp: resq 1
endptr: resq 1
display_env_value: resq 1
x11_display_number: resq 1
x11_screen_number: resq 1
x11_unix_socket_path: resq 1
x11_protocol: resq 1
x11_host: resq 1
xauth_file_fd: resd 1
; TODO move these pointers to .data with initialization of zero_ascii_string
; and remove the initializers
x11_unix_socket: resd 1
x11_env_specified_protocol: resb 8
display_number_digits: resb 1
alignb 2
xauth_struc: resb xauth_size
alignb 2
sockaddr_un_struc: resb sockaddr_un_size
alignb 8 
stat_struc: resb stat_size



section .data ; Data on disk-------------------------------------------------
display_env_name: db "DISPLAY",0
display_env_name_len: equ $ - display_env_name - 1
xauthority_env_name: db "XAUTHORITY",0
XAUTHORITY_ENV_NAME_LEN: equ $ - xauthority_env_name - 1
unix_and_colon: db "unix:", 0
unix_and_colon_len: equ $ - unix_and_colon - 1
unix_and_slash: db "unix/", 0
unix_and_slash_len: equ $ - unix_and_colon - 1
x11_path_unix_base: db "/tmp/.X11-unix/X", 0
x11_test: db "unix:/ok/ok", 0
;alignb 2
;sockaddr_unstruc:
;    istruc sockaddr_un
;        at .sun_family, dw AF_UNIX
;        at .sun_path, times 108 db 0; TODO make sure end of this is initialized to 0
;    iend

; Misc constants -----------------------------------------
ARGC_MAX_CUSTOM: equ 2000000
UINT64_MAX: equ 0xFFFFFFFFFFFFFFFF
UNIX_CONNECTION: equ 0
TCP_CONNECTION: equ 1
ULLONG_MAX_LEN: equ 10

