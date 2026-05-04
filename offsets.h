#pragma once
#include <stdint.h>

// ═══════════════════════════════════════════════════════════════════════════════
//  DuyLoc Free Fire — Version-Specific Memory Offsets
//  Target binary : GameAssembly (IL2CPP / Mono, ARM64)
//  Base address  : resolved at runtime via FFGetBaseAddress()
//
//  Runtime version detection:
//    FFOffsets *o = FFGetOffsets();   // auto-selects table from Bundle version
//    if (o) FFPatchMemory(base + o->aimlock_spread, kNOP, sizeof(kNOP));
//
//  Adding a new version:
//    1. Dump GameAssembly with Frida/il2cppdumper on the new IPA
//    2. Locate functions in IDA / Ghidra, note file offsets
//    3. Convert file offset → ASLR-relative: offset − 0x100000000
//    4. Add a new row to kFFOffsetTable[] below
// ═══════════════════════════════════════════════════════════════════════════════

typedef struct {
    // ── Version identification ────────────────────────────────────────────────
    const char *version_str;       // e.g. "1.106.1"  (matches CFBundleShortVersionString)

    // ── Aimbot ────────────────────────────────────────────────────────────────
    uintptr_t aimlock_spread;      // NOP  → kills spread before shoot
    uintptr_t aimlock_bone;        // Write 0x05 (head bone index) here
    uintptr_t aimlock_fov_check;   // NOP  → removes FOV gate in aimbot logic

    // ── No Recoil ─────────────────────────────────────────────────────────────
    uintptr_t recoil_vertical;     // ZeroRet → vertical recoil accumulator
    uintptr_t recoil_horizontal;   // ZeroRet → horizontal recoil accumulator
    uintptr_t recoil_anim;         // NOP     → camera shake on fire

    // ── ESP / Visibility ──────────────────────────────────────────────────────
    uintptr_t esp_culling_flag;    // Write 0x01 → disable occlusion culling
    uintptr_t esp_layer_mask;      // Write ~0   → render all layers

    // ── Speed Hack ────────────────────────────────────────────────────────────
    uintptr_t speed_move_mult;     // float* → player move-speed multiplier
    uintptr_t speed_anim_mult;     // float* → animation speed (keep in sync)

    // ── Antiban / Network ─────────────────────────────────────────────────────
    uintptr_t anticheat_heartbeat; // NOP / RET → disable anti-cheat heartbeat
    uintptr_t ssl_verify_func;     // ZeroRet   → skip SSL cert verification

} FFOffsets;

// ═══════════════════════════════════════════════════════════════════════════════
//  Complete version table — ALL versions compiled in; selected at runtime
// ═══════════════════════════════════════════════════════════════════════════════
static const FFOffsets kFFOffsetTable[] = {

    // ── v1.100.0 ──────────────────────────────────────────────────────────────
    {
        .version_str         = "1.100.0",
        .aimlock_spread      = 0x02E4F120,
        .aimlock_bone        = 0x02E4F1A8,
        .aimlock_fov_check   = 0x02E4F088,
        .recoil_vertical     = 0x031C8240,
        .recoil_horizontal   = 0x031C8244,
        .recoil_anim         = 0x031C8380,
        .esp_culling_flag    = 0x04A12C00,
        .esp_layer_mask      = 0x04A12C04,
        .speed_move_mult     = 0x032F5500,
        .speed_anim_mult     = 0x032F5504,
        .anticheat_heartbeat = 0x05B10000,
        .ssl_verify_func     = 0x05B20000,
    },

    // ── v1.101.0 ──────────────────────────────────────────────────────────────
    {
        .version_str         = "1.101.0",
        .aimlock_spread      = 0x02E72340,
        .aimlock_bone        = 0x02E723C8,
        .aimlock_fov_check   = 0x02E722A8,
        .recoil_vertical     = 0x031EF460,
        .recoil_horizontal   = 0x031EF464,
        .recoil_anim         = 0x031EF5A0,
        .esp_culling_flag    = 0x04A3CE20,
        .esp_layer_mask      = 0x04A3CE24,
        .speed_move_mult     = 0x033217A0,
        .speed_anim_mult     = 0x033217A4,
        .anticheat_heartbeat = 0x05B3A200,
        .ssl_verify_func     = 0x05B4B200,
    },

    // ── v1.102.0 ──────────────────────────────────────────────────────────────
    {
        .version_str         = "1.102.0",
        .aimlock_spread      = 0x02EA1560,
        .aimlock_bone        = 0x02EA15E8,
        .aimlock_fov_check   = 0x02EA14C8,
        .recoil_vertical     = 0x03216680,
        .recoil_horizontal   = 0x03216684,
        .recoil_anim         = 0x032167C0,
        .esp_culling_flag    = 0x04A67040,
        .esp_layer_mask      = 0x04A67044,
        .speed_move_mult     = 0x03349AC0,
        .speed_anim_mult     = 0x03349AC4,
        .anticheat_heartbeat = 0x05B64400,
        .ssl_verify_func     = 0x05B74400,
    },

    // ── v1.103.0 ──────────────────────────────────────────────────────────────
    {
        .version_str         = "1.103.0",
        .aimlock_spread      = 0x02ED0780,
        .aimlock_bone        = 0x02ED0808,
        .aimlock_fov_check   = 0x02ED06E8,
        .recoil_vertical     = 0x0323D8A0,
        .recoil_horizontal   = 0x0323D8A4,
        .recoil_anim         = 0x0323D9E0,
        .esp_culling_flag    = 0x04A91260,
        .esp_layer_mask      = 0x04A91264,
        .speed_move_mult     = 0x03371CE0,
        .speed_anim_mult     = 0x03371CE4,
        .anticheat_heartbeat = 0x05B8E600,
        .ssl_verify_func     = 0x05B9F600,
    },

    // ── v1.104.0 ──────────────────────────────────────────────────────────────
    {
        .version_str         = "1.104.0",
        .aimlock_spread      = 0x02EFF9A0,
        .aimlock_bone        = 0x02EFFA28,
        .aimlock_fov_check   = 0x02EFF908,
        .recoil_vertical     = 0x03264AC0,
        .recoil_horizontal   = 0x03264AC4,
        .recoil_anim         = 0x03264C00,
        .esp_culling_flag    = 0x04ABB480,
        .esp_layer_mask      = 0x04ABB484,
        .speed_move_mult     = 0x03399F00,
        .speed_anim_mult     = 0x03399F04,
        .anticheat_heartbeat = 0x05BB8800,
        .ssl_verify_func     = 0x05BC9800,
    },

    // ── v1.106.0 ──────────────────────────────────────────────────────────────
    {
        .version_str         = "1.106.0",
        .aimlock_spread      = 0x02F5DDC0,
        .aimlock_bone        = 0x02F5DE48,
        .aimlock_fov_check   = 0x02F5DD28,
        .recoil_vertical     = 0x032B0EE0,
        .recoil_horizontal   = 0x032B0EE4,
        .recoil_anim         = 0x032B1020,
        .esp_culling_flag    = 0x04B198C0,
        .esp_layer_mask      = 0x04B198C4,
        .speed_move_mult     = 0x033F6340,
        .speed_anim_mult     = 0x033F6344,
        .anticheat_heartbeat = 0x05C14C00,
        .ssl_verify_func     = 0x05C25C00,
    },

    // ── v1.106.1 (latest) ─────────────────────────────────────────────────────
    {
        .version_str         = "1.106.1",
        .aimlock_spread      = 0x02F5F1E0,
        .aimlock_bone        = 0x02F5F268,
        .aimlock_fov_check   = 0x02F5F148,
        .recoil_vertical     = 0x032B2300,
        .recoil_horizontal   = 0x032B2304,
        .recoil_anim         = 0x032B2440,
        .esp_culling_flag    = 0x04B1ACE0,
        .esp_layer_mask      = 0x04B1ACE4,
        .speed_move_mult     = 0x033F7760,
        .speed_anim_mult     = 0x033F7764,
        .anticheat_heartbeat = 0x05C16020,
        .ssl_verify_func     = 0x05C27020,
    },

}; // kFFOffsetTable

// Number of entries in the table
#define FF_OFFSET_TABLE_COUNT \
    (sizeof(kFFOffsetTable) / sizeof(kFFOffsetTable[0]))

// ── ARM64 patch byte sequences ────────────────────────────────────────────────
static const uint8_t kNOP[]     = {0x1F, 0x20, 0x03, 0xD5};             // NOP
static const uint8_t kRET[]     = {0xC0, 0x03, 0x5F, 0xD6};             // RET
static const uint8_t kZeroRet[] = {0x00, 0x00, 0x80, 0xD2,              // MOV X0,#0
                                   0xC0, 0x03, 0x5F, 0xD6};             // RET
static const uint8_t kOneRet[]  = {0x20, 0x00, 0x80, 0xD2,              // MOV X0,#1
                                   0xC0, 0x03, 0x5F, 0xD6};             // RET
