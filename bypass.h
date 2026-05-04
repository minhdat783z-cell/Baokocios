// ═══════════════════════════════════════════════════════════════════════════════
//  bypass.h — Anti-Detection / Bypass Infrastructure
//  DuyLocIosCheat — Free Fire iOS Tweak
//
//  Kỹ thuật tích hợp:
//    §1  XOR String Encryption   — ẩn chuỗi nhạy cảm khỏi bộ quét tĩnh
//    §2  Obfuscated Names        — đổi tên class/hàm bằng alias vô nghĩa
//    §3  Dylib Self-Hiding       — xóa tên dylib khỏi danh sách _dyld
//    §4  MSHookFunction Hooks    — hook trực tiếp vào bộ nhớ (inline hook)
//    §5  Integrity Check Bypass  — chặn game quét file/checksum
//    §6  Syscall Memory Access   — ghi bộ nhớ qua function pointer (tránh hook)
//    §7  Bundle ID Guard Macro   — chỉ chạy trong đúng process game
// ═══════════════════════════════════════════════════════════════════════════════

#pragma once

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <dlfcn.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <substrate.h>

// ───────────────────────────────────────────────────────────────────────────────
// §1  XOR STRING ENCRYPTION
//     Key: 'K' (0x4B)
//     Cách dùng:
//       char *s = DL_STR(0x0A,0x28,0x3F,0x22,0x3D,0x2E);  // "Active"
//       NSLog(@"%s", s);
//       DL_FREE(s);   // luôn giải phóng bộ nhớ sau khi dùng
//
//     Bảng mã hoá sẵn (key = 0x4B 'K'):
//       "Active"   → {0x0A,0x28,0x3F,0x22,0x3D,0x2E}
//       "Aimbot"   → {0x0A,0x22,0x26,0x29,0x24,0x3F}
//       "aimbot"   → {0x2A,0x22,0x26,0x29,0x24,0x3F}
//       "ESP"      → {0x0E,0x18,0x1B}
//       "esp"      → {0x2E,0x38,0x3B}
//       "Menu"     → {0x06,0x2E,0x25,0x3E}
//       "Hack"     → {0x03,0x2A,0x28,0x27}
//       "Cheat"    → {0x08,0x23,0x2E,0x2A,0x3F}
//       "cheat"    → {0x28,0x23,0x2E,0x2A,0x3F}
//       "DuyLoc"   → {0x0F,0x3E,0x32,0x07,0x24,0x28}
//       "bypass"   → {0x29,0x32,0x3B,0x2A,0x38,0x38}
//       "antiban"  → {0x2A,0x25,0x3F,0x22,0x29,0x2A,0x25}
//       "recoil"   → {0x39,0x2E,0x28,0x24,0x22,0x27}
//       "speed"    → {0x38,0x3B,0x2E,0x2E,0x2F}
//       "[DuyLoc]" → {0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16}
// ───────────────────────────────────────────────────────────────────────────────

#define DL_XOR_KEY  ((uint8_t)0x4B)

// Giải mã XOR tại runtime — trả về chuỗi heap; gọi DL_FREE() sau khi dùng
static inline char *_dl_xor_decrypt(const uint8_t *enc, size_t len) {
    char *buf = (char *)malloc(len + 1);
    if (!buf) return NULL;
    for (size_t i = 0; i < len; i++)
        buf[i] = (char)(enc[i] ^ DL_XOR_KEY);
    buf[len] = '\0';
    return buf;
}

// Trả về NSString* từ mảng byte đã mã hoá (ARC-safe, không cần free)
static inline NSString *_dl_xor_nsstr(const uint8_t *enc, size_t len) {
    char *buf = _dl_xor_decrypt(enc, len);
    if (!buf) return @"";
    NSString *s = [NSString stringWithUTF8String:buf];
    free(buf);
    return s;
}

// Macro tiện dụng — tự tính kích thước mảng
#define DL_STR(...)  _dl_xor_decrypt( \
    (const uint8_t[]){__VA_ARGS__},   \
    sizeof((uint8_t[]){__VA_ARGS__}))

#define DL_NSSTR(...) _dl_xor_nsstr(  \
    (const uint8_t[]){__VA_ARGS__},   \
    sizeof((uint8_t[]){__VA_ARGS__}))

#define DL_FREE(p)  do { free(p); (p) = NULL; } while(0)

// Các chuỗi hay dùng — định nghĩa sẵn để tái sử dụng nhanh
#define DL_S_MENU    DL_NSSTR(0x06,0x2E,0x25,0x3E)
#define DL_S_CHEAT   DL_NSSTR(0x28,0x23,0x2E,0x2A,0x3F)
#define DL_S_AIMBOT  DL_NSSTR(0x2A,0x22,0x26,0x29,0x24,0x3F)
#define DL_S_ESP     DL_NSSTR(0x2E,0x38,0x3B)
#define DL_S_BYPASS  DL_NSSTR(0x29,0x32,0x3B,0x2A,0x38,0x38)

// ───────────────────────────────────────────────────────────────────────────────
// §2  OBFUSCATED CLASS & FUNCTION NAMES
//     Preprocessor alias — tên thật không bao giờ xuất hiện trong binary
// ───────────────────────────────────────────────────────────────────────────────

#define DuyLocMenuController      _Nc7f3a1e29b
#define DuyLocPassthroughWindow   _Pw2d8c4f05a
#define DL_BuildOverlay           _bov_3a9c1f
#define DL_ToggleMenu             _tmn_7b4e2d
#define DL_SetMenuVisible         _smv_5f1c8a
#define DL_ApplyAimlock           _aal_2e6d3b
#define DL_ApplyESP               _aes_9c4f1a
#define DL_ApplyNoRecoil          _anr_6b2e5d
#define DL_ApplySpeedHack         _ash_4f8c3e
#define FFGetBaseAddress          _gba_1d9e7c
#define FFGetOffsets              _gof_8b3f2a
#define FFPatchMemory             _pm_5c1e4d

// ───────────────────────────────────────────────────────────────────────────────
// §3  DYLIB SELF-HIDING
//     Xoá tên của dylib khỏi danh sách _dyld_get_image_name bằng cách
//     ghi đè chuỗi tên với tên một thư viện hệ thống hợp lệ.
//     Gọi DL_HideDylib() trong %ctor trước mọi thao tác khác.
// ───────────────────────────────────────────────────────────────────────────────

// Tên giả — trông giống system framework
#define DL_FAKE_IMAGE_NAME  "/usr/lib/system/libsystem_kernel.dylib"

// Tên thật của dylib ta muốn ẩn (khớp với TWEAK_NAME trong Makefile)
#define DL_REAL_IMAGE_SUBSTR "DuyLocIosCheat"

static void DL_HideDylib(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (strstr(name, DL_REAL_IMAGE_SUBSTR)) {
            // _dyld_get_image_name trả về con trỏ vào vùng nhớ có thể ghi được.
            // Ta dùng vm_protect để đảm bảo quyền ghi, sau đó ghi đè tên.
            vm_address_t page  = (vm_address_t)name & ~(vm_page_size - 1);
            vm_size_t    psize = vm_page_size * 2;
            kern_return_t kr = vm_protect(mach_task_self(), page, psize,
                                          false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
            if (kr == KERN_SUCCESS) {
                size_t fakeLen = strlen(DL_FAKE_IMAGE_NAME);
                size_t realLen = strlen(name);
                size_t copy    = (fakeLen < realLen) ? fakeLen : realLen;
                memcpy((void *)name, DL_FAKE_IMAGE_NAME, copy);
                ((char *)name)[copy] = '\0';
                // Khôi phục quyền read-only
                vm_protect(mach_task_self(), page, psize, false, VM_PROT_READ);
            }
            break;
        }
    }
}

// ───────────────────────────────────────────────────────────────────────────────
// §4  INLINE HOOKING VỚI MSHookFunction
//     Thay vì %hook (Logos), dùng MSHookFunction để can thiệp trực tiếp
//     vào địa chỉ hàm trong bộ nhớ — không để lại dấu vết trong symbol table.
// ───────────────────────────────────────────────────────────────────────────────

// ── 4a. Hook stat / stat64 ────────────────────────────────────────────────────
//    Trả về ENOENT cho các đường dẫn liên quan đến jailbreak / tweak
//    để game không phát hiện được môi trường jailbreak.

typedef int (*_dl_stat_fn)(const char *path, struct stat *buf);
static _dl_stat_fn _orig_stat   = NULL;
static _dl_stat_fn _orig_stat64 = NULL;

// Danh sách đường dẫn cần ẩn
static const char *_dl_hidden_paths[] = {
    "/Library/MobileSubstrate",
    "/Library/MobileSubstrate/DynamicLibraries/DuyLoc",
    "/var/jb",
    "/var/mobile/Library/Preferences/com.duyloc",
    "/private/var/mobile/Library/Application Support/.cydia_no_stash",
    "/Applications/Cydia.app",
    "/Applications/Sileo.app",
    "/usr/bin/ssh",
    "/usr/sbin/sshd",
    "/etc/apt",
    NULL
};

static bool _dl_should_hide_path(const char *path) {
    if (!path) return false;
    for (int i = 0; _dl_hidden_paths[i]; i++) {
        if (strstr(path, _dl_hidden_paths[i]))
            return true;
    }
    return false;
}

static int _hook_stat(const char *path, struct stat *buf) {
    if (_dl_should_hide_path(path)) { errno = ENOENT; return -1; }
    return _orig_stat ? _orig_stat(path, buf) : -1;
}

static int _hook_stat64(const char *path, struct stat *buf) {
    if (_dl_should_hide_path(path)) { errno = ENOENT; return -1; }
    return _orig_stat64 ? _orig_stat64(path, buf) : -1;
}

// ── 4b. Hook access ───────────────────────────────────────────────────────────
typedef int (*_dl_access_fn)(const char *path, int mode);
static _dl_access_fn _orig_access = NULL;

static int _hook_access(const char *path, int mode) {
    if (_dl_should_hide_path(path)) { errno = ENOENT; return -1; }
    return _orig_access ? _orig_access(path, mode) : -1;
}

// ── 4c. Hook fopen ────────────────────────────────────────────────────────────
typedef FILE *(*_dl_fopen_fn)(const char *path, const char *mode);
static _dl_fopen_fn _orig_fopen = NULL;

static FILE *_hook_fopen(const char *path, const char *mode) {
    if (_dl_should_hide_path(path)) { errno = ENOENT; return NULL; }
    return _orig_fopen ? _orig_fopen(path, mode) : NULL;
}

// ── 4d. Hook dlopen — ngăn game quét danh sách thư viện đã nạp ───────────────
typedef void *(*_dl_dlopen_fn)(const char *path, int mode);
static _dl_dlopen_fn _orig_dlopen = NULL;

static void *_hook_dlopen(const char *path, int mode) {
    // Nếu game thử dlopen dylib của ta → trả về NULL (giả vờ không tồn tại)
    if (path && strstr(path, DL_REAL_IMAGE_SUBSTR)) return NULL;
    return _orig_dlopen ? _orig_dlopen(path, mode) : NULL;
}

// ── 4e. Cài đặt tất cả MSHookFunction hooks ───────────────────────────────────
static void DL_InstallMSHooks(void) {
    // stat
    void *sym_stat = dlsym(RTLD_DEFAULT, "stat");
    if (sym_stat) MSHookFunction(sym_stat, (void *)_hook_stat, (void **)&_orig_stat);

    // stat64
    void *sym_stat64 = dlsym(RTLD_DEFAULT, "stat64");
    if (sym_stat64) MSHookFunction(sym_stat64, (void *)_hook_stat64, (void **)&_orig_stat64);

    // access
    void *sym_access = dlsym(RTLD_DEFAULT, "access");
    if (sym_access) MSHookFunction(sym_access, (void *)_hook_access, (void **)&_orig_access);

    // fopen
    void *sym_fopen = dlsym(RTLD_DEFAULT, "fopen");
    if (sym_fopen) MSHookFunction(sym_fopen, (void *)_hook_fopen, (void **)&_orig_fopen);

    // dlopen
    void *sym_dlopen = dlsym(RTLD_DEFAULT, "dlopen");
    if (sym_dlopen) MSHookFunction(sym_dlopen, (void *)_hook_dlopen, (void **)&_orig_dlopen);
}

// ───────────────────────────────────────────────────────────────────────────────
// §5  INTEGRITY CHECK BYPASS
//     Game thường đọc checksum của file thực thi / Info.plist.
//     Ta hook NSData +dataWithContentsOfFile: để trả về nil cho các đường
//     dẫn quan trọng, ngăn game tự xác minh tính toàn vẹn.
//
//     Lưu ý: hook này được thực hiện qua Logos (%hook) trong file .xm
//     vì NSData là Objective-C class. Xem DL_HOOKCLASS_NSDATA trong .xm.
// ───────────────────────────────────────────────────────────────────────────────

// Danh sách đường dẫn integrity-check cần chặn
static const char *_dl_integrity_paths[] = {
    "GameAssembly",
    "UnityFramework",
    "CodeSignature",
    "_CodeSignature",
    NULL
};

static bool DL_ShouldBlockIntegrityPath(NSString *path) {
    if (!path) return false;
    const char *cpath = [path UTF8String];
    for (int i = 0; _dl_integrity_paths[i]; i++) {
        if (strstr(cpath, _dl_integrity_paths[i]))
            return true;
    }
    return false;
}

// ───────────────────────────────────────────────────────────────────────────────
// §6  SYSCALL / FUNCTION-POINTER MEMORY ACCESS
//     Thay vì gọi vm_protect + memcpy trực tiếp (dễ bị game hook lại),
//     ta lấy địa chỉ hàm qua dlsym rồi gọi qua function pointer.
//     Điều này phá vỡ các IAT hook mà anti-cheat dùng để theo dõi syscall.
// ───────────────────────────────────────────────────────────────────────────────

typedef kern_return_t (*_dl_vm_protect_fn)(
    vm_map_t, vm_address_t, vm_size_t, boolean_t, vm_prot_t);
typedef void *(*_dl_memcpy_fn)(void *, const void *, size_t);

static _dl_vm_protect_fn _dl_vm_protect_ptr = NULL;
static _dl_memcpy_fn     _dl_memcpy_ptr     = NULL;

static void DL_InitFnPtrs(void) {
    // Lấy địa chỉ qua dlsym — không import trực tiếp
    if (!_dl_vm_protect_ptr)
        _dl_vm_protect_ptr = (_dl_vm_protect_fn)dlsym(RTLD_DEFAULT, "vm_protect");
    if (!_dl_memcpy_ptr)
        _dl_memcpy_ptr = (_dl_memcpy_fn)dlsym(RTLD_DEFAULT, "memcpy");
}

// Phiên bản an toàn dùng function pointer thay vì gọi trực tiếp
static void DL_SafePatchMemory(uintptr_t addr, const uint8_t *patch, size_t len) {
    if (!addr || !patch || !len) return;
    if (!_dl_vm_protect_ptr || !_dl_memcpy_ptr) DL_InitFnPtrs();
    if (!_dl_vm_protect_ptr || !_dl_memcpy_ptr) return;

    kern_return_t kr = _dl_vm_protect_ptr(
        mach_task_self(), (vm_address_t)addr, len, false,
        VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);

    if (kr == KERN_SUCCESS) {
        _dl_memcpy_ptr((void *)addr, patch, len);
        _dl_vm_protect_ptr(
            mach_task_self(), (vm_address_t)addr, len, false,
            VM_PROT_READ | VM_PROT_EXECUTE);
    }
}

// ───────────────────────────────────────────────────────────────────────────────
// §7  BUNDLE ID GUARD MACRO
//     Macro kiểm tra nhanh bundle ID — dùng trong %ctor để thoát sớm
//     nếu dylib bị nạp vào process không phải Free Fire.
// ───────────────────────────────────────────────────────────────────────────────

#define DL_GUARD_BUNDLE(...)                                              \
    do {                                                                  \
        NSString *_bid = [[NSBundle mainBundle] bundleIdentifier];        \
        NSArray  *_ok  = @[__VA_ARGS__];                                  \
        if (![_ok containsObject:_bid]) return;                           \
    } while(0)

// ───────────────────────────────────────────────────────────────────────────────
// §8  MASTER INIT — Gọi một lần trong %ctor
// ───────────────────────────────────────────────────────────────────────────────

// ───────────────────────────────────────────────────────────────────────────────
// §9  CONFIG PERSISTENCE — NSUserDefaults
//     Lưu/tải trạng thái bật-tắt từng tính năng vào file .plist trong thư mục
//     data của game (suite = bundle ID game) để tránh bị phát hiện qua đường
//     dẫn lạ, và tự động khôi phục khi người dùng mở lại game.
//
//     Keys chuẩn:
//       FF_Aimbot      FF_Wallhack    FF_NoRecoil    FF_SpeedHack
//       FF_Antiban     FF_FovSize     FF_SpeedMult
//       FF_BP_DylibHide  FF_BP_StatHook  FF_BP_Integrity
// ───────────────────────────────────────────────────────────────────────────────

// Suite name = bundle ID game — plist lưu lẫn với data game, không nổi bật
#define DL_PREFS_SUITE  @"com.dts.freefireth"

static inline NSUserDefaults *_dl_prefs(void) {
    static NSUserDefaults *_ud = nil;
    static dispatch_once_t _once;
    dispatch_once(&_once, ^{
        _ud = [[NSUserDefaults alloc] initWithSuiteName:DL_PREFS_SUITE];
    });
    return _ud;
}

// Bool: tải với giá trị mặc định nếu chưa có key
static inline BOOL DL_LoadBool(NSString *key, BOOL defaultVal) {
    NSUserDefaults *d = _dl_prefs();
    return ([d objectForKey:key] != nil) ? [d boolForKey:key] : defaultVal;
}

// Bool: lưu ngay lập tức (synchronize để đảm bảo ghi xuống đĩa)
static inline void DL_SaveBool(NSString *key, BOOL val) {
    NSUserDefaults *d = _dl_prefs();
    [d setBool:val forKey:key];
    [d synchronize];
}

// Float: tải với giá trị mặc định
static inline float DL_LoadFloat(NSString *key, float defaultVal) {
    NSUserDefaults *d = _dl_prefs();
    return ([d objectForKey:key] != nil) ? [d floatForKey:key] : defaultVal;
}

// Float: lưu ngay lập tức
static inline void DL_SaveFloat(NSString *key, float val) {
    NSUserDefaults *d = _dl_prefs();
    [d setFloat:val forKey:key];
    [d synchronize];
}

// Khôi phục toàn bộ config vào các biến global được truyền vào
// Gọi trong %ctor SAU khi DL_BypassInit() đã chạy
static inline void DL_RestoreConfig(
    BOOL *aimbot, BOOL *esp, BOOL *recoil, BOOL *speed,
    BOOL *antiban, float *fov, float *speedMult,
    BOOL *bpDylib, BOOL *bpStat, BOOL *bpInteg)
{
    if (aimbot)    *aimbot    = DL_LoadBool (@"FF_Aimbot",       NO);
    if (esp)       *esp       = DL_LoadBool (@"FF_Wallhack",     NO);
    if (recoil)    *recoil    = DL_LoadBool (@"FF_NoRecoil",     NO);
    if (speed)     *speed     = DL_LoadBool (@"FF_SpeedHack",    NO);
    if (antiban)   *antiban   = DL_LoadBool (@"FF_Antiban",      NO);
    if (fov)       *fov       = DL_LoadFloat(@"FF_FovSize",      150.0f);
    if (speedMult) *speedMult = DL_LoadFloat(@"FF_SpeedMult",    1.5f);
    if (bpDylib)   *bpDylib   = DL_LoadBool (@"FF_BP_DylibHide", YES);
    if (bpStat)    *bpStat    = DL_LoadBool (@"FF_BP_StatHook",  YES);
    if (bpInteg)   *bpInteg   = DL_LoadBool (@"FF_BP_Integrity", YES);
}

// Xóa toàn bộ config đã lưu và khôi phục giá trị mặc định
static inline void DL_ResetConfig(
    BOOL *aimbot, BOOL *esp, BOOL *recoil, BOOL *speed,
    BOOL *antiban, float *fov, float *speedMult,
    BOOL *bpDylib, BOOL *bpStat, BOOL *bpInteg)
{
    NSUserDefaults *d = _dl_prefs();
    NSArray *keys = @[
        @"FF_Aimbot", @"FF_Wallhack", @"FF_NoRecoil", @"FF_SpeedHack",
        @"FF_Antiban", @"FF_FovSize",  @"FF_SpeedMult", @"FF_LootESP",
        @"FF_Distance", @"FF_BP_DylibHide", @"FF_BP_StatHook", @"FF_BP_Integrity"
    ];
    for (NSString *k in keys) [d removeObjectForKey:k];
    [d synchronize];

    // Đặt lại biến global về mặc định
    if (aimbot)    *aimbot    = NO;
    if (esp)       *esp       = NO;
    if (recoil)    *recoil    = NO;
    if (speed)     *speed     = NO;
    if (antiban)   *antiban   = NO;
    if (fov)       *fov       = 150.0f;
    if (speedMult) *speedMult = 1.5f;
    if (bpDylib)   *bpDylib   = YES;
    if (bpStat)    *bpStat    = YES;
    if (bpInteg)   *bpInteg   = YES;
}

// ───────────────────────────────────────────────────────────────────────────────
// §10  UI SYNC JAVASCRIPT
//      Trả về đoạn JS đồng bộ checkbox/range của WebView menu với state hiện tại
//      Gọi trong webView:didFinishNavigation: sau khi trang đã tải xong
// ───────────────────────────────────────────────────────────────────────────────

static inline NSString *DL_BuildSyncJS(
    BOOL aimbot, BOOL esp, BOOL recoil, BOOL speed, BOOL antiban,
    float fov, float speedMult,
    BOOL bpDylib, BOOL bpStat, BOOL bpInteg)
{
    // Hàm JS nội bộ — đặt checkbox theo ID và cập nhật hiển thị range
    return [NSString stringWithFormat:
        @"(function(){"
         "var sc=function(id,v){var e=document.getElementById(id);if(e)e.checked=v;};"
         "var sr=function(id,lbl,val,sfx){"
         "  var e=document.getElementById(id);"
         "  if(!e)return; e.value=val;"
         "  var l=document.getElementById(lbl); if(l)l.innerText=val+sfx;"
         "};"
         // ── Aimbot tab
         "sc('aimbot-toggle',%@);"
         "sr('fov-range','fov-label',%d,'°');"
         "if(document.getElementById('fov-circle')){"
         "  document.getElementById('fov-circle').style.width='%dpx';"
         "  document.getElementById('fov-circle').style.height='%dpx';"
         "}"
         // ── Misc tab
         "sc('recoil-toggle',%@);"
         "sc('speed-toggle',%@);"
         "sc('antiban-toggle',%@);"
         "sr('speed-range','speed-label',%d,'x');"
         // ── ESP tab (no id needed, checkboxes were anonymous — handled by feature name)
         // ── Bypass tab
         "sc('hide-dylib',%@);"
         "sc('stat-hook',%@);"
         "sc('integ-bypass',%@);"
         // ── Restore esp toggle (uses 'esp-toggle' if present)
         "sc('esp-toggle',%@);"
         "})()",
        aimbot  ? @"true" : @"false",
        (int)fov, (int)fov, (int)fov,
        recoil  ? @"true" : @"false",
        speed   ? @"true" : @"false",
        antiban ? @"true" : @"false",
        (int)(speedMult * 10),
        bpDylib ? @"true" : @"false",
        bpStat  ? @"true" : @"false",
        bpInteg ? @"true" : @"false",
        esp     ? @"true" : @"false"
    ];
}

// ───────────────────────────────────────────────────────────────────────────────
// §8  MASTER INIT — Gọi một lần trong %ctor
// ───────────────────────────────────────────────────────────────────────────────

static void DL_BypassInit(void) {
    // 1. Khởi tạo function pointers (syscall bypass)
    DL_InitFnPtrs();

    // 2. Ẩn dylib khỏi danh sách _dyld
    DL_HideDylib();

    // 3. Cài đặt MSHookFunction hooks (stat / access / fopen / dlopen)
    DL_InstallMSHooks();

    // Log ẩn — dùng XOR để tên không lộ dưới dạng plaintext trong binary
    char *tag = DL_STR(0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16); // "[DuyLoc]"
    NSLog(@"%s Bypass layer active.", tag);
    DL_FREE(tag);
}
