#define SENTINEL_BIZ_EXPORTS
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <cstddef>
#include <cstring>
#include "biz_api.h"

#pragma comment(linker, "/EXPORT:BizOcallDispatch")

extern "C" {
    uint64_t g_portal_active_frame = 0u;
    volatile LONG g_portal_busy = 0;

    uint32_t __cdecl BizHermitCall(BizHermitCallFrame* frame);
    uint32_t __cdecl BizHermitHeartbeat(BizTickContext* ctx, BizHermitCallFrame* scratch_frame);
    void     __cdecl BizOcallDispatch(void);
    void     __cdecl BizAbortLanding(void);
    uint32_t __cdecl BizComputeCore(uint32_t seed);

    extern const char     kBizBanner[];
    extern const uint64_t kBizConstTable[];
    extern const uint8_t  kBizTextReserve[];
    extern uint8_t        kBizDataReserve[];
}

static_assert(sizeof(BizHermitCallFrame) == 104u, "BizHermitCallFrame size mismatch with biz_portal.asm");
static_assert(offsetof(BizHermitCallFrame, cookie) == 0u, "cookie offset");
static_assert(offsetof(BizHermitCallFrame, target_fn_va) == 8u, "target_fn_va offset");
static_assert(offsetof(BizHermitCallFrame, private_stack_top) == 16u, "private_stack_top offset");
static_assert(offsetof(BizHermitCallFrame, status_out) == 56u, "status_out offset");
static_assert(offsetof(BizHermitCallFrame, return_value) == 64u, "return_value offset");
static_assert(offsetof(BizHermitCallFrame, enter_cpu) == 72u, "enter_cpu offset");
static_assert(offsetof(BizHermitCallFrame, exit_cpu) == 80u, "exit_cpu offset");
static_assert(offsetof(BizHermitCallFrame, saved_outside_rsp) == 88u, "saved_outside_rsp offset");
static_assert(offsetof(BizHermitCallFrame, saved_inside_rsp) == 96u, "saved_inside_rsp offset");

namespace {

HMODULE g_biz_module = nullptr;
void*   g_ocall_scratch = nullptr;
uint32_t g_initialized = 0u;

void PreCommitAndTouchSections() noexcept {
    // Touch BIZPRT, BIZTXT, BIZRDT read-only (keeps MEM_IMAGE + Shared=1, zero COW).
    volatile uint8_t sink = *reinterpret_cast<const volatile uint8_t*>(&BizHermitCall);
    const uint64_t txt_base = reinterpret_cast<uint64_t>(&BizComputeCore) & ~uint64_t{0xFFFu};
    for (uint32_t off = 0u; off < SENTINEL_BIZ_TEXT_RESERVE_BYTES; off += 4096u) {
        sink ^= *reinterpret_cast<const volatile uint8_t*>(txt_base + off);
    }
    const uint64_t rdt_base = reinterpret_cast<uint64_t>(&kBizBanner[0]) & ~uint64_t{0xFFFu};
    for (uint32_t off = 0u; off < SENTINEL_BIZ_RDATA_RESERVE_BYTES; off += 4096u) {
        sink ^= *reinterpret_cast<const volatile uint8_t*>(rdt_base + off);
    }
    // Pre-commit BIZDAT writable pages once at startup so Guest PTEs are Present+Writable+NX
    // before any Ring -1 overlay pins them (zero #PF / COW fault during EPTP_inside execution).
    for (uint32_t off = 0u; off < SENTINEL_BIZ_DATA_RESERVE_BYTES; off += 4096u) {
        kBizDataReserve[off] = 0u;
    }
    (void)sink;
}

}  // namespace

extern "C" BIZ_API uint32_t __cdecl BizInitialize(void) {
    if (g_initialized != 0u) return 1u;
    if (!g_ocall_scratch) {
        g_ocall_scratch = HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, SENTINEL_BIZ_OCALL_SCRATCH_BYTES);
        if (!g_ocall_scratch) return 0u;
    }
    PreCommitAndTouchSections();
    g_initialized = 1u;
    return 1u;
}

extern "C" BIZ_API void __cdecl BizShutdown(void) {
    g_initialized = 0u;
    if (g_ocall_scratch) {
        SecureZeroMemory(g_ocall_scratch, SENTINEL_BIZ_OCALL_SCRATCH_BYTES);
        HeapFree(GetProcessHeap(), 0u, g_ocall_scratch);
        g_ocall_scratch = nullptr;
    }
}

extern "C" BIZ_API uint32_t __cdecl BizComputeChecksum(const void* data, uint32_t size, uint32_t seed) {
    uint32_t h = BizComputeCore(seed ^ 0x811C9DC5u);
    if (!data || size == 0u) return h;
    const auto* bytes = static_cast<const uint8_t*>(data);
    for (uint32_t i = 0u; i < size; ++i) {
        h ^= static_cast<uint32_t>(bytes[i]);
        h *= 0x01000193u;
    }
    return h;
}

extern "C" BIZ_API uint32_t __cdecl BizCompute(uint32_t seed) {
    return BizComputeCore(seed);
}

extern "C" BIZ_API const char* __cdecl BizReadBanner(void) {
    return kBizBanner;
}

extern "C" BIZ_API uint32_t __cdecl BizGetLayout(BizSectionLayout* out_layout) {
    if (!out_layout) return 0u;
    std::memset(out_layout, 0, sizeof(*out_layout));
    out_layout->abi_version = SENTINEL_BIZ_LAYOUT_ABI_VERSION;
    out_layout->struct_size = static_cast<uint32_t>(sizeof(BizSectionLayout));
    out_layout->module_base_va = reinterpret_cast<uint64_t>(g_biz_module);
    out_layout->portal_va = reinterpret_cast<uint64_t>(&BizHermitCall) & ~uint64_t{0xFFFu};
    out_layout->portal_size = 4096u;
    out_layout->host_text_va = reinterpret_cast<uint64_t>(&BizComputeCore) & ~uint64_t{0xFFFu};
    out_layout->host_text_size = SENTINEL_BIZ_TEXT_RESERVE_BYTES;
    out_layout->host_rdata_va = reinterpret_cast<uint64_t>(&kBizBanner[0]) & ~uint64_t{0xFFFu};
    out_layout->host_rdata_size = SENTINEL_BIZ_RDATA_RESERVE_BYTES;
    out_layout->host_data_va = reinterpret_cast<uint64_t>(&kBizDataReserve[0]) & ~uint64_t{0xFFFu};
    out_layout->host_data_size = SENTINEL_BIZ_DATA_RESERVE_BYTES;
    out_layout->hermit_call_va = reinterpret_cast<uint64_t>(&BizHermitCall);
    out_layout->hermit_heartbeat_va = reinterpret_cast<uint64_t>(&BizHermitHeartbeat);
    out_layout->ocall_dispatch_va = reinterpret_cast<uint64_t>(&BizOcallDispatch);
    out_layout->abort_landing_va = reinterpret_cast<uint64_t>(&BizAbortLanding);
    out_layout->ocall_scratch_va = reinterpret_cast<uint64_t>(g_ocall_scratch);
    out_layout->ocall_scratch_size = g_ocall_scratch ? SENTINEL_BIZ_OCALL_SCRATCH_BYTES : 0u;
    return 1u;
}

extern "C" BIZ_API uint32_t __cdecl BizTick(BizTickContext* ctx) {
    if (!ctx || ctx->struct_size < sizeof(BizTickContext)) return 0u;
    if (g_initialized == 0u) {
        BizInitialize();
    }
    ctx->ocall_scratch_base = g_ocall_scratch;
    ctx->ocall_scratch_size = g_ocall_scratch ? SENTINEL_BIZ_OCALL_SCRATCH_BYTES : 0u;
    ctx->biz_module_base = reinterpret_cast<uint64_t>(g_biz_module);
    ctx->portal_va = reinterpret_cast<uint64_t>(&BizHermitCall) & ~uint64_t{0xFFFu};
    ctx->ocall_dispatch_va = reinterpret_cast<uint64_t>(&BizOcallDispatch);

    const uint32_t checksum = BizComputeChecksum(
        ctx->player_state, ctx->player_state_size, static_cast<uint32_t>(ctx->frame_index));
    ctx->checksum_out = checksum;

    // Benign autonomous heartbeat probe inside BIZPRT.
    // When VTX is absent or disarmed, CPUID returns normal CPU values and returns immediately.
    BizHermitCallFrame local_frame{};
    (void)BizHermitHeartbeat(ctx, &local_frame);
    return checksum;
}

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_biz_module = hinst;
        DisableThreadLibraryCalls(hinst);
    }
    return TRUE;
}
