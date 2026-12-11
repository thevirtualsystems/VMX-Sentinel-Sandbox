#ifndef SENTINEL_BIZ_API_H
#define SENTINEL_BIZ_API_H

#include <stdint.h>

#ifdef SENTINEL_BIZ_EXPORTS
#define BIZ_API __declspec(dllexport)
#else
#define BIZ_API __declspec(dllimport)
#endif

#define SENTINEL_BIZ_LAYOUT_ABI_VERSION 2u
#define SENTINEL_BIZ_TICK_ABI_VERSION   1u
#define SENTINEL_BIZ_BANNER             "VMX_SENTINEL_BIZ_HOST_V2"
#define SENTINEL_BIZ_MAGIC_XOR          0x4C454749u
#define SENTINEL_BIZ_MAGIC_ADD          0x11223344u
#define SENTINEL_BIZ_TEXT_RESERVE_BYTES (512u * 1024u)
#define SENTINEL_BIZ_RDATA_RESERVE_BYTES (256u * 1024u)
#define SENTINEL_BIZ_DATA_RESERVE_BYTES (256u * 1024u)
#define SENTINEL_BIZ_OCALL_SCRATCH_BYTES (16u * 1024u)

#ifdef __cplusplus
extern "C" {
#endif

typedef struct BizHermitCallFrame {
    uint32_t cookie;              /* +0  */
    uint32_t reserved;            /* +4  */
    uint64_t target_fn_va;        /* +8  */
    uint64_t private_stack_top;   /* +16 */
    uint64_t arg0;                /* +24 */
    uint64_t arg1;                /* +32 */
    uint64_t arg2;                /* +40 */
    uint64_t arg3;                /* +48 */
    uint64_t status_out;          /* +56 */
    uint64_t return_value;        /* +64 */
    uint32_t enter_cpu;           /* +72 */
    uint32_t pad0;                /* +76 */
    uint32_t exit_cpu;            /* +80 */
    uint32_t pad1;                /* +84 */
    uint64_t saved_outside_rsp;   /* +88 */
    uint64_t saved_inside_rsp;    /* +96 */
} BizHermitCallFrame;

typedef struct BizTickContext {
    uint32_t abi_version;
    uint32_t struct_size;
    uint32_t process_id;
    uint32_t player_state_size;
    uint64_t frame_index;
    void*    player_state;
    void*    ocall_scratch_base;
    uint32_t ocall_scratch_size;
    uint32_t checksum_out;
    uint64_t biz_module_base;
    uint64_t portal_va;
    uint64_t ocall_dispatch_va;
    uint64_t reserved[2];
} BizTickContext;

typedef struct BizSectionLayout {
    uint32_t abi_version;
    uint32_t struct_size;
    uint64_t module_base_va;
    uint64_t portal_va;
    uint32_t portal_size;
    uint32_t reserved0;
    uint64_t host_text_va;
    uint32_t host_text_size;
    uint32_t reserved1;
    uint64_t host_rdata_va;
    uint32_t host_rdata_size;
    uint32_t reserved2;
    uint64_t host_data_va;
    uint32_t host_data_size;
    uint32_t reserved3;
    uint64_t hermit_call_va;
    uint64_t hermit_heartbeat_va;
    uint64_t ocall_dispatch_va;
    uint64_t abort_landing_va;
    uint64_t ocall_scratch_va;
    uint32_t ocall_scratch_size;
    uint32_t pad;
} BizSectionLayout;

BIZ_API uint32_t    __cdecl BizInitialize(void);
BIZ_API uint32_t    __cdecl BizTick(BizTickContext* ctx);
BIZ_API void        __cdecl BizShutdown(void);
BIZ_API uint32_t    __cdecl BizComputeChecksum(const void* data, uint32_t size, uint32_t seed);
BIZ_API uint32_t    __cdecl BizCompute(uint32_t seed);
BIZ_API const char* __cdecl BizReadBanner(void);
BIZ_API uint32_t    __cdecl BizGetLayout(BizSectionLayout* out_layout);

#ifdef __cplusplus
}
#endif

#endif
