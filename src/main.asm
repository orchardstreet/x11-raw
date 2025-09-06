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

	; Get number of program arguments (argc)
	mov rax, qword [rsp]
	mov qword [argc], rax
	cmp rax, 0
	je exit.failure
	cmp rax, ARG_MAX_CUSTOM
	ja exit.failure

	; Get array of program start arg strings (argv)
	lea rcx, qword [rsp + 8]
	mov qword [argv], rcx

	; Get array of environment variable strings (envp)
	lea rax, qword [rsp + 8 + rax * 8 + 8]
	cmp qword [rax], 0
	je exit.failure
	mov qword [envp], rax

	; Get value of "DISPLAY" environment variable name, if any
	mov rdi, display_env_name ; Pointer to "DISPLAY"
	mov rsi, display_env_name_len ; Length of "DISPLAY"
	call getenv_custom
	cmp rax, 0 ; If getenv found no DISPLAY value, exit program
	je exit.failure
	cmp byte [rax], 0 ; If getenv DISPLAY value is empty, exit program
	je exit.failure
	mov [display_env_value], rax


	; Get value of "XAUTHORITY" environment variable name, if any
	mov rdi, xauthority_env_name ; Pointer to "XAUTHORITY"
	mov rsi, XAUTHORITY_ENV_NAME_LEN ; Length of "XAUTHORITY"
	call getenv_custom
	cmp rax, 0 ; If getenv found no XAUTHORITY value, exit program
	je exit.failure
	cmp byte [rax], 0 ; If getenv XAUTHORITY value is empty, exit program
	je exit.failure
	mov [xauthority_env_value], rax


exit: ; Exit program -----------------------------------------------------------

	.success:
	mov rdi, SYSCALL_EXIT_SUCCESS
	jmp .finish

	.failure:
	mov rdi, SYSCALL_EXIT_FAILURE

	.finish:
	mov rax, SYSCALL_EXIT
	syscall


getenv_custom: ; Subroutine ----------------------------------------------------
; getenv_custom -- Return the address of an environment variable value string 
; in envp given a corresponding environment variable name passed to the 
; subroutine
;
; envp array looks like this ["env_name=env_value","env_name=env_value", ...]
; e.g. ["DISPLAY=:0","XAUTHORITY=~/.xauthority", ...]
;
; IN: rdi = Env name, rsi = Env name length excluding null character	
; OUT: eax = Address of environment variable value string on success
; and 0 on failure

	cmp rsi, 0
	je .env_name_not_found

	mov r8, rdi ; Store first arg in r8 because cmps overwrites rdi
	mov r9, rsi ; Stores second arg in r9 because cmps overwrite rsi
	mov rdx, qword [envp] ; Put array of env strings in rdx

	; Iterate through envp string array to find a matching env name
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


section .bss ; Memory allocated on start------------------------------------
argc: resq 1
argv: resq 1
envp: resq 1
display_env_value: resq 1
xauthority_env_value: resq 1


section .data ;data in binary on disk---------------------------------------
display_env_name: db "DISPLAY",0
display_env_name_len: equ $ - display_env_name - 1
xauthority_env_name: db "XAUTHORITY",0
XAUTHORITY_ENV_NAME_LEN: equ $ - xauthority_env_name - 1
SYSCALL_EXIT: equ 60
SYSCALL_EXIT_SUCCESS: equ 0
SYSCALL_EXIT_FAILURE: equ 1
ARG_MAX_CUSTOM: equ 2000000

