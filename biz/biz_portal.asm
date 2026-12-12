option casemap:none

EXTERN g_portal_active_frame:QWORD
EXTERN g_portal_busy:DWORD

PUBLIC BizHermitCall
PUBLIC BizHermitHeartbeat
PUBLIC BizOcallDispatch
PUBLIC BizAbortLanding
PUBLIC BizComputeCore
PUBLIC kBizTextReserve
PUBLIC kBizConstTable
PUBLIC kBizBanner
PUBLIC kBizDataReserve

; Dedicated isolated 4 KiB executable portal section (MEM_IMAGE, R-X, Shared=1).
; Identical HPA in both EPTP_outside and EPTP_inside (XU=1 in both views).
BIZPRT SEGMENT ALIGN(4096) 'CODE'

; uint32_t BizHermitCall(BizHermitCallFrame* frame /* rcx */)
BizHermitCall PROC
    push rbx
    push rbp
    push rsi
    push rdi
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40                 ; 16-byte aligned; [rsp+32] holds frame*

    mov eax, 1
    xchg eax, dword ptr [g_portal_busy]
    test eax, eax
    jnz hc_busy

    mov rbp, rcx
    mov qword ptr [rsp + 32], rbp
    mov qword ptr [g_portal_active_frame], rbp
    mov qword ptr [rbp + 88], rsp  ; saved_outside_rsp

    ; Issue GATE_ENTER (EAX=0x4fff00b1, ECX=cookie, RDX=outside_rsp, R8=abort_rip, R9=0)
    mov eax, 4fff00b1h
    mov ecx, dword ptr [rbp + 0]
    mov rdx, rsp
    lea r8, [BizAbortLanding]
    xor r9d, r9d
    cpuid

    cmp eax, 4d31494eh          ; VTX_M11_GATE_ENTER_ACK
    jne hc_rejected

    mov dword ptr [rbp + 72], ebx  ; enter_cpu

    ; Switch RSP to private inside stack with 256-byte top margin for 16-arg OCALL copy.
    mov rax, qword ptr [rbp + 16]
    sub rax, 256
    mov rsp, rax

    mov r10, qword ptr [rbp + 8]   ; target_fn_va
    mov rcx, qword ptr [rbp + 24]  ; arg0
    mov rdx, qword ptr [rbp + 32]  ; arg1
    mov r8,  qword ptr [rbp + 40]  ; arg2
    mov r9,  qword ptr [rbp + 48]  ; arg3
    call r10

    mov r12, rax                   ; preserve target return value

    ; Switch back to normal outside stack BEFORE GATE_EXIT.
    mov rbp, qword ptr [g_portal_active_frame]
    mov rsp, qword ptr [rbp + 88]

    mov eax, 4fff00b2h
    mov ecx, dword ptr [rbp + 0]
    xor r9d, r9d
    cpuid

    mov dword ptr [rbp + 80], ebx  ; exit_cpu
    mov qword ptr [rbp + 64], r12  ; return_value
    mov qword ptr [rbp + 56], 0    ; status_out = 0
    xor eax, eax
    mov qword ptr [g_portal_active_frame], rax
    mov dword ptr [g_portal_busy], eax
    mov eax, 1
    jmp portal_epilogue

hc_rejected:
    mov qword ptr [rbp + 56], 0ffffffffh
    mov qword ptr [rbp + 64], rax
    xor eax, eax
    mov qword ptr [g_portal_active_frame], rax
    mov dword ptr [g_portal_busy], eax
    jmp portal_epilogue

hc_busy:
    xor eax, eax
    jmp portal_epilogue
BizHermitCall ENDP

; uint32_t BizHermitHeartbeat(BizTickContext* ctx /* rcx */, BizHermitCallFrame* frame /* rdx */)
; Autonomous zero-write heartbeat probe:
;   - When VTX is absent or disarmed: CPUID returns normal values -> returns 0 cleanly.
;   - When VTX M12+ Hermit Crab is armed for this PID: Ring -1 authenticates (CR3, CPL==3,
;     RIP in BIZPRT), switches to EPTP_inside, and returns:
;       EAX = 0x4d31494e (ACK), EBX = cpu, ECX = ephemeral_cookie,
;       RDX = armed_entry_va, R8 = private_stack_top.
BizHermitHeartbeat PROC
    push rbx
    push rbp
    push rsi
    push rdi
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40                 ; 16-byte aligned; [rsp+32] holds frame*

    mov eax, 1
    xchg eax, dword ptr [g_portal_busy]
    test eax, eax
    jnz hb_busy

    mov r12, rcx                ; BizTickContext* ctx
    mov rbp, rdx                ; BizHermitCallFrame* frame
    mov qword ptr [rsp + 32], rbp
    mov qword ptr [g_portal_active_frame], rbp
    mov qword ptr [rbp + 88], rsp  ; saved_outside_rsp

    ; Issue M12 autonomous heartbeat GATE_ENTER (R9=2, ECX=0)
    mov eax, 4fff00b1h
    xor ecx, ecx
    mov rdx, rsp
    lea r8, [BizAbortLanding]
    mov r9d, 2
    cpuid

    cmp eax, 4d31494eh          ; VTX_M11_GATE_ENTER_ACK
    jne hb_not_armed

    mov dword ptr [rbp + 0], ecx   ; ephemeral cookie (wiped before return)
    mov dword ptr [rbp + 72], ebx  ; enter_cpu
    mov qword ptr [rbp + 8], rdx   ; armed_entry_va
    mov qword ptr [rbp + 16], r8   ; private_stack_top

    test rdx, rdx
    jz hb_exit_inside
    test r8, r8
    jz hb_exit_inside

    ; Switch RSP to private inside stack with 256-byte top margin for 16-arg OCALL copy.
    mov rax, r8
    sub rax, 256
    mov rsp, rax

    mov rcx, r12                ; arg0 = BizTickContext*
    call rdx
    mov r13, rax                ; preserve return value
    jmp hb_switch_back

hb_exit_inside:
    xor r13d, r13d

hb_switch_back:
    mov rbp, qword ptr [g_portal_active_frame]
    mov rsp, qword ptr [rbp + 88]

    mov eax, 4fff00b2h
    mov ecx, dword ptr [rbp + 0]
    xor r9d, r9d
    cpuid

    mov dword ptr [rbp + 0], 0     ; wipe ephemeral cookie
    mov dword ptr [rbp + 80], ebx  ; exit_cpu
    mov qword ptr [rbp + 64], r13  ; return_value
    mov qword ptr [rbp + 56], 0    ; status_out = 0
    xor eax, eax
    mov qword ptr [g_portal_active_frame], rax
    mov dword ptr [g_portal_busy], eax
    mov eax, 1
    jmp portal_epilogue

hb_not_armed:
    mov qword ptr [rbp + 56], 0
    mov qword ptr [rbp + 64], 0
    xor eax, eax
    mov qword ptr [g_portal_active_frame], rax
    mov dword ptr [g_portal_busy], eax
    jmp portal_epilogue

hb_busy:
    xor eax, eax
    jmp portal_epilogue

; Entered directly from VMX Root on MBEC User-NX Trap, Watchdog Abort, or OCALL re-entry abort.
BizAbortLanding::
    mov rbp, qword ptr [rsp + 32]
    mov dword ptr [rbp + 0], 0     ; wipe ephemeral cookie
    mov qword ptr [rbp + 56], rax
    mov qword ptr [rbp + 64], rdx
    xor eax, eax
    mov qword ptr [g_portal_active_frame], rax
    mov dword ptr [g_portal_busy], eax
    mov eax, 2

portal_epilogue::
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rdi
    pop rsi
    pop rbp
    pop rbx
    ret
BizHermitHeartbeat ENDP

; Shared 16-argument OCALL exit-gate trampoline (Iron Law #3, M12 upgraded).
; Entered from a 32-byte OCALL stub with R10 = real Win32 API VA, RSP = inside_rsp (%16 == 8).
BizOcallDispatch PROC
    mov r11, qword ptr [g_portal_active_frame]
    mov qword ptr [r11 + 96], rsp      ; saved_inside_rsp
    mov rax, qword ptr [r11 + 88]      ; outside_rsp (%16 == 0)
    sub rax, 256                       ; 0x100-byte aligned outside OCALL frame

    ; Preserve caller non-volatiles + inside_rsp on outside frame
    mov qword ptr [rax + 128], rbx
    mov qword ptr [rax + 136], r12
    mov qword ptr [rax + 144], r13
    mov qword ptr [rax + 152], r14
    mov qword ptr [rax + 160], r15
    mov qword ptr [rax + 168], rsi
    mov qword ptr [rax + 176], rdi
    mov qword ptr [rax + 184], rsp     ; inside_rsp
    mov qword ptr [rax + 192], rbp

    ; Copy 12 stack arguments (args 5..16) from inside_rsp while still in EPTP_inside
    mov rbx, qword ptr [rsp + 40]
    mov qword ptr [rax + 32], rbx
    mov rbx, qword ptr [rsp + 48]
    mov qword ptr [rax + 40], rbx
    mov rbx, qword ptr [rsp + 56]
    mov qword ptr [rax + 48], rbx
    mov rbx, qword ptr [rsp + 64]
    mov qword ptr [rax + 56], rbx
    mov rbx, qword ptr [rsp + 72]
    mov qword ptr [rax + 64], rbx
    mov rbx, qword ptr [rsp + 80]
    mov qword ptr [rax + 72], rbx
    mov rbx, qword ptr [rsp + 88]
    mov qword ptr [rax + 80], rbx
    mov rbx, qword ptr [rsp + 96]
    mov qword ptr [rax + 88], rbx
    mov rbx, qword ptr [rsp + 104]
    mov qword ptr [rax + 96], rbx
    mov rbx, qword ptr [rsp + 112]
    mov qword ptr [rax + 104], rbx
    mov rbx, qword ptr [rsp + 120]
    mov qword ptr [rax + 112], rbx
    mov rbx, qword ptr [rsp + 128]
    mov qword ptr [rax + 120], rbx

    ; Hold real Win32 target & register arguments across CPUID GATE_EXIT
    mov r12, r10                       ; real Win32 API VA
    mov r13, r11                       ; frame*
    mov r14, rcx                       ; arg0
    mov r15, rdx                       ; arg1
    mov rsi, r8                        ; arg2
    mov rdi, r9                        ; arg3

    ; Switch to outside stack BEFORE leaving EPTP_inside
    mov rsp, rax

    ; Issue GATE_EXIT with R9=1 (OCALL exit)
    mov eax, 4fff00b2h
    mov ecx, dword ptr [r13 + 0]
    mov r9d, 1
    cpuid

    ; Call real Win32 API in normal EPTP_outside (full interrupts & NMI enabled)
    mov rcx, r14
    mov rdx, r15
    mov r8,  rsi
    mov r9,  rdi
    call r12
    mov r14, rax                       ; save Win32 return value

    ; Re-enter EPTP_inside via GATE_ENTER with R9=1 (OCALL reenter)
    mov eax, 4fff00b1h
    mov ecx, dword ptr [r13 + 0]
    mov rdx, qword ptr [r13 + 88]      ; outside_rsp
    lea r8,  [BizAbortLanding]
    mov r9d, 1
    cpuid

    ; Guard against mid-OCALL VTX disarm/unload before returning into BIZTXT
    cmp eax, 4d31494eh
    jne ocall_reenter_aborted

    ; Restore Win32 return value, caller non-volatiles, and switch back to private stack
    mov rax, r14
    mov r10, qword ptr [rsp + 184]     ; inside_rsp
    mov rbx, qword ptr [rsp + 128]
    mov r12, qword ptr [rsp + 136]
    mov r13, qword ptr [rsp + 144]
    mov r14, qword ptr [rsp + 152]
    mov r15, qword ptr [rsp + 160]
    mov rsi, qword ptr [rsp + 168]
    mov rdi, qword ptr [rsp + 176]
    mov rbp, qword ptr [rsp + 192]
    mov rsp, r10
    ret

ocall_reenter_aborted:
    mov rsp, qword ptr [r13 + 88]
    mov eax, 0ffffffffh
    xor edx, edx
    jmp BizAbortLanding
BizOcallDispatch ENDP

BIZPRT ENDS

; Dedicated 256 KiB (64-page) MEM_IMAGE R-- host read-only reserve (Shared=1).
BIZRDT SEGMENT ALIGN(4096) READ 'CONST'
kBizBanner LABEL BYTE
    db 'VMX_SENTINEL_BIZ_HOST_V2', 0
    align 64
kBizConstTable LABEL QWORD
    dq 32768 dup (4C4547495442495Ah)
BIZRDT ENDS

; Dedicated 512 KiB (128-page) MEM_IMAGE R-X host code reserve (Shared=1),
; placed contiguously before BIZDAT for UnifiedSingleImageBase zero-decode relocation.
BIZTXT SEGMENT ALIGN(4096) EXECUTE READ 'DATA'
BizComputeCore PROC
    mov eax, ecx
    xor eax, 4C454749h
    add eax, 11223344h
    ret
BizComputeCore ENDP
    align 16
kBizTextReserve LABEL BYTE
    db 524288 dup (90h)
BIZTXT ENDS

; Dedicated 256 KiB (64-page) MEM_IMAGE RW- host data reserve (zero-VAD Blue .data + stack + heap).
BIZDAT SEGMENT ALIGN(4096) READ WRITE 'DATA'
kBizDataReserve LABEL BYTE
    db 262144 dup (?)
BIZDAT ENDS

END
