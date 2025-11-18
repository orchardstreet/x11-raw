; TODO don't alter envp, instead just save lengths for all x11 vars from DISPLAY, most already done!
; TODO don't use abstract sockets
; TODO align beginning of structures as largest elmement, and add buffer at end to align end at size of largest element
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
%include "src/stdlib.inc"

section .text

_start: ; Start of program----------------------------------------------------

    ; Must be at beginning of program or end of nops
    mov rdi, rsp
    call init_stdlib
    cmp rax, -1
    je exit.failure

    ; Check envp is not null and argc is non-0
    cmp qword[envp], 0 ; Check if any envp string actually exist
    je exit.failure ; If none exist, exit because we need a couple
    cmp qword[argc], 0
    je exit.failure ; If argc is 0, exit as failure

    ; Get value of "DISPLAY" environment variable name, if any
    mov rdi, display_env_name ; Pointer to "DISPLAY"
    mov rsi, display_env_name_len ; Length of "DISPLAY"
    call getenv
    cmp rax, 0 ; If getenv found no DISPLAY value, exit program
    je exit.failure
    cmp byte [rax], 0 ; If getenv DISPLAY value is empty, exit program
    je exit.failure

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
; `x11_display number`, `x11_screen_number`, `x11_domain` and `x11_protocol` 
; pointers all default to null but may be changed in this function
; `x11_unix_socket_path` is set `unix_base` at start of function, but may
; change 
push r12
push r13
mov r8, rdi
; Defaults
mov rax, UNIX_CONNECTION
mov qword[x11_unix_socket_path], x11_path_unix_base 
mov r13, PROTOCOL_NOT_SET
mov r12, DOMAIN_NOT_SET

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
        mov byte[rax], 0 ; 0 out dot ('.')

        ; Is there a valid screen number after dot ('.')?
        inc rax
        mov qword[x11_screen_number], rax ; Save in case it is
        mov rdi, rax
        push rdi
        call validate_display_or_screen_number
        cmp rax, -1
        je exit.failure
        ; Yes, screen number is valid! :)
        ; Is number null terminated?, if not exit
        pop rdi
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
    mov qword[x11_display_number], zero_string
    ; display number set to 0, screen is NULL
    jmp .end


.unix_path_not_specified:
; Structure for unix path not specified is as follows:
; [protocol /][domain]:disp_number[.screen]
; Check for slash (text before slash is protocol), if text before slash 
; reads unix, ignore,
; else 0 out slash and  save the protocol, skip past slash.
;
; Then check for ':', which must exist.
; Then check for domain, "unix" is in domain field, ignore, else
; 0 out ':' and save domain. Skip past the colon, and then check for valid 
; display number, if not valid then exit. Then check for '.' after disp_num, if it exists
; 0 it out, and check past it for valid screen number, if not valid, exit
; Then check for null character at end of string and if doesn't exist, exit
; If domain doesn't exist, then is a UNIX connection, else a TCP connection
; If protocol is set but not domain, exit as error
mov r9, r8 ; to browse path with
mov rdi, r8
mov rsi, '/'
call strchr
cmp rax, 0
je .get_domain  ; protocol not set
mov byte[rax], 0 ; 0 out slash
inc rax ; move past slash
mov r9, rax ; save position past slash

mov rdi, r8
mov rsi, unix_and_slash
mov rcx, unix_and_slash_len
cld
rep cmpsb
jnz .protocol_not_unix; 
mov r13, PROTOCOL_IS_UNIX  ; If protocol is unix, save as such in r13
jmp .save_protocol
.protocol_not_unix:
mov r13, PROTOCOL_IS_TCP  ; If protocol is not unix, save as such in r13
.save_protocol:
mov qword[x11_protocol], r8 ; Save protocol

.get_domain: ; we are at either start of env value or one past slash
mov rdi, r9
mov rsi, ':'
call strchr
cmp rax, 0
je exit.failure
cmp rax, r9
je .get_display ; no domain, skip and get display
; There is something in domain field, check if it reads "unix"
mov rdi, r9
mov rsi, unix
mov rcx, unix_len
cld
rep cmpsb
jnz .domain_not_unix 
mov r12, DOMAIN_IS_UNIX
jmp .save_domain
.domain_not_unix:
mov rdi, r9
mov rsi, localhost
mov rcx, localhost_len
cld
rep cmpsb
jnz .domain_not_unix_or_localhost ; Domain is not unix or localhost
; Domain is localhost
mov r12, DOMAIN_IS_LOCALHOST
jmp .save_domain
.domain_not_unix_or_localhost:
mov r12, DOMAIN_IS_NOT_UNIX_OR_LOCALHOST
.save_domain:
mov byte[rax], 0
mov qword[x11_domain], r9 ; A domain exists, save it!

.get_display:
inc rax ; Move past ':' and get display number, if none exists, exit
mov rdi, rax
push rdi
call validate_display_or_screen_number
cmp rax, -1
je exit.failure ; not a valid display number
pop rdi
mov qword[x11_display_number], rdi
add rdi, rax ; move past display number

; Screen number
cmp byte[rdi], '.'
jne .check_for_null_char
mov byte[rdi], 0 ; 0 out screen number for domain
inc rdi
; Validate screen number
push rdi
call validate_display_or_screen_number
cmp rax, -1
je exit.failure
pop rdi
mov qword[x11_screen_number], rdi
add rdi, rax

.check_for_null_char:
cmp byte[rdi], 0
jne exit.failure ; DISPLAY env doesn't end properly after display or
                 ; screen number, exit


; Misconfigurations
; If protocol is set and domain is not set, exit
cmp r13, PROTOCOL_NOT_SET
je .end_first_misconfig
cmp r12, DOMAIN_NOT_SET
je exit.failure
.end_first_misconfig:
; If protocol is unix, and domain is not unix or localhost, exit
cmp r13, PROTOCOL_IS_UNIX
je .second_misconfig
jmp .end_second_misconfig
.second_misconfig:
cmp r12, DOMAIN_IS_NOT_UNIX_OR_LOCALHOST
je exit.failure
.end_second_misconfig:
; If protocol is tcp, and domain is unix, exit
cmp r13, PROTOCOL_IS_TCP
je .third_misconfig
jmp .end_third_misconfig
.third_misconfig:
cmp r12, DOMAIN_IS_UNIX
je exit.failure
.end_third_misconfig:

; If DOMAIN_NOT_LOCALHOST_OR_UNIX or PROTOCOL_IS_TCP
; then its a tcp connection, else unix connection
cmp r12, DOMAIN_IS_NOT_UNIX_OR_LOCALHOST
je .is_tcp_connection
cmp r13, PROTOCOL_IS_TCP
je .is_tcp_connection

.is_unix_connection:
mov rax, UNIX_CONNECTION
jmp .end

; else is TCP connection
.is_tcp_connection:
mov rax, TCP_CONNECTION

.end:
pop r12
pop r13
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

connect_via_unix: ; Subroutine ----------------------------
; if x11_unix_socket_path == x11_path_unix_base
; construct new path and have x11_unix_socket_path point to it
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

    ; Connect to the socket
    mov rdi, rax
    mov rax, SYS_CONNECT
    mov rsi, sockaddr_un_struc
    lea rdx, sockaddr_un_size
    syscall
    cmp rax, 0
    jl exit.failure_custom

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

; Structures ----------------------------------------------------------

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
endptr: resq 1
x11_display_number: resq 1
x11_screen_number: resq 1
x11_unix_socket_path: resq 1
x11_protocol: resq 1
x11_domain: resq 1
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
zero_string: db "0", 0
display_env_name: db "DISPLAY",0
display_env_name_len: equ $ - display_env_name - 1
xauthority_env_name: db "XAUTHORITY",0
XAUTHORITY_ENV_NAME_LEN: equ $ - xauthority_env_name - 1
localhost: db "localhost", 0
localhost_len: equ $ - localhost - 1
unix: db "unix", 0
unix_len: equ $ - unix - 1
unix_and_colon: db "unix:", 0
unix_and_colon_len: equ $ - unix_and_colon - 1
unix_and_slash: db "unix/", 0
unix_and_slash_len: equ $ - unix_and_colon - 1
x11_path_unix_base: db "/tmp/.X11-unix/X", 0
;alignb 2
;sockaddr_unstruc:
;    istruc sockaddr_un
;        at .sun_family, dw AF_UNIX
;        at .sun_path, times 108 db 0; TODO make sure end of this is initialized to 0
;    iend

; Misc constants -----------------------------------------
UNIX_CONNECTION: equ 0
TCP_CONNECTION: equ 1
ULLONG_MAX_LEN: equ 10
PROTOCOL_NOT_SET: equ 0
PROTOCOL_IS_UNIX: equ 1
PROTOCOL_IS_TCP: equ 2
DOMAIN_NOT_SET: equ 0
DOMAIN_IS_UNIX: equ 1
DOMAIN_IS_LOCALHOST: equ 2
DOMAIN_IS_NOT_UNIX_OR_LOCALHOST: equ 3
