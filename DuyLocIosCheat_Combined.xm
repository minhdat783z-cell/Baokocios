#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <Foundation/Foundation.h>
#import <substrate.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <dlfcn.h>
#include "offsets.h"
#include "bypass.h"

// ─── Feature flags ────────────────────────────────────────────────────────────
static BOOL g_aimlockEnabled   = NO;
static BOOL g_espEnabled       = NO;
static BOOL g_noRecoilEnabled  = NO;
static BOOL g_antibanEnabled   = NO;
static BOOL g_speedHackEnabled = NO;
static float g_fovSize         = 150.0f;
static float g_speedMultiplier = 1.5f;

// ─── Bypass feature flags ─────────────────────────────────────────────────────
static BOOL g_bypassDylibHide  = YES;  // Dylib hiding luôn bật mặc định
static BOOL g_bypassStatHook   = YES;  // stat/fopen hook luôn bật mặc định
static BOOL g_bypassIntegrity  = YES;  // Integrity check bypass luôn bật mặc định

// ─── Free Fire bundle IDs ─────────────────────────────────────────────────────
#define FF_BUNDLE_GLOBAL  @"com.dts.freefireth"
#define FF_BUNDLE_MAX     @"com.dts.freefiremax"
#define FF_BUNDLE_LITE    @"com.garena.game.fflite"

// ─── Passthrough window ───────────────────────────────────────────────────────
// When the menu panel is hidden, all touches must pass through the overlay
// window to the game underneath — otherwise the login screen and in-game UI
// are completely blocked.  Only the floating toggle button stays tappable.
@interface DuyLocPassthroughWindow : UIWindow
@property (nonatomic, assign) BOOL menuVisible;
@end

@implementation DuyLocPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self) return nil;   // bare window → pass through
    if (self.menuVisible) return hit;      // menu open → normal handling

    // Menu closed: allow ONLY the toggle button (and its label) to receive touch.
    // Walk up the responder chain to check ancestry.
    UIView *v = hit;
    while (v) {
        if ([v isKindOfClass:[UIButton class]]) return hit;  // it's our toggle btn
        v = v.superview;
    }
    return nil;  // everything else (WKWebView area) → pass through to game
}
@end

// ─── Forward declarations ─────────────────────────────────────────────────────
@interface DuyLocMenuController : NSObject <WKNavigationDelegate, WKScriptMessageHandler>
+ (instancetype)sharedInstance;
- (void)showMenu;
- (void)hideMenu;
- (void)_injectVersionLabel:(NSString *)ver offsetTable:(const FFOffsets *)o;
@end

// ─── Free Fire: Unity AppController interface ─────────────────────────────────
@interface UnityAppController : UIResponder <UIApplicationDelegate>
- (void)applicationDidFinishLaunching:(UIApplication *)application;
- (void)applicationDidBecomeActive:(UIApplication *)application;
@end

// ─── Utility: get base address of a loaded dylib/image ───────────────────────
// IMPORTANT: _dyld_get_image_vmaddr_slide() returns the ASLR *slide*, not the
// actual load address.  The real base is the MachO header pointer itself.
static uintptr_t FFGetBaseAddress(void) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && (strstr(name, "UnityFramework") || strstr(name, "GameAssembly"))) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return 0;
}

// ─── Runtime version detection ────────────────────────────────────────────────
// Reads CFBundleShortVersionString from the host app's Info.plist and returns
// the matching FFOffsets entry, or NULL if the version is not in the table.
static const FFOffsets *FFGetOffsets(void) {
    // Cache result — version never changes within a process lifetime
    static const FFOffsets *cached = NULL;
    static BOOL resolved = NO;
    if (resolved) return cached;
    resolved = YES;

    NSString *bundleVer = [[NSBundle mainBundle]
                           objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (!bundleVer) {
        NSLog(@"[DuyLoc-FF] Could not read CFBundleShortVersionString");
        return NULL;
    }

    const char *ver = [bundleVer UTF8String];
    for (size_t i = 0; i < FF_OFFSET_TABLE_COUNT; i++) {
        if (strcmp(kFFOffsetTable[i].version_str, ver) == 0) {
            cached = &kFFOffsetTable[i];
            NSLog(@"[DuyLoc-FF] Matched offset table for v%s (%zu/%zu)",
                  ver, i + 1, FF_OFFSET_TABLE_COUNT);
            return cached;
        }
    }

    // Partial match: strip patch component and try again (e.g. "1.106.x" → "1.106")
    NSArray *parts = [bundleVer componentsSeparatedByString:@"."];
    if (parts.count >= 2) {
        NSString *prefix = [NSString stringWithFormat:@"%@.%@.", parts[0], parts[1]];
        const FFOffsets *lastMatch = NULL;
        for (size_t i = 0; i < FF_OFFSET_TABLE_COUNT; i++) {
            if (strncmp(kFFOffsetTable[i].version_str,
                        [prefix UTF8String], [prefix length]) == 0) {
                lastMatch = &kFFOffsetTable[i];
            }
        }
        if (lastMatch) {
            cached = lastMatch;
            NSLog(@"[DuyLoc-FF] Partial match v%s → using table v%s",
                  ver, lastMatch->version_str);
            return cached;
        }
    }

    // Fallback: use the last (newest) entry in the table
    cached = &kFFOffsetTable[FF_OFFSET_TABLE_COUNT - 1];
    NSLog(@"[DuyLoc-FF] Unknown version %s, falling back to v%s",
          ver, cached->version_str);
    return cached;
}

// ─── Utility: safe memory patch ───────────────────────────────────────────────
static void FFPatchMemory(uintptr_t addr, const uint8_t *patch, size_t len) {
    if (addr == 0 || patch == NULL || len == 0) return;
    kern_return_t kr = vm_protect(mach_task_self(), (vm_address_t)addr, len, false,
                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr == KERN_SUCCESS) {
        memcpy((void *)addr, patch, len);
        vm_protect(mach_task_self(), (vm_address_t)addr, len, false,
                   VM_PROT_READ | VM_PROT_EXECUTE);
    }
}

// ─── HTML/CSS/JS menu template ────────────────────────────────────────────────
static NSString *menuHTML(void) {
    return @"<!DOCTYPE html>"
    "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'>"
    "<style>"
    "* { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, sans-serif; }"
    "body { background: transparent; }"
    "#menu-panel {"
    "  position: fixed; top: 60px; left: 10px; width: 310px;"
    "  background: rgba(10,10,15,0.96); border: 1px solid #ff4400;"
    "  border-radius: 12px; overflow: hidden; user-select: none;"
    "  box-shadow: 0 8px 32px rgba(255,68,0,0.3);"
    "}"
    "#title-bar {"
    "  background: linear-gradient(90deg,#ff4400,#cc2200);"
    "  color: #fff; font-weight: 700; font-size: 14px;"
    "  padding: 10px 14px; display: flex; justify-content: space-between; align-items: center;"
    "  cursor: move;"
    "}"
    "#title-bar span:first-child::before { content: '🔥 '; }"
    "#close-btn { cursor: pointer; font-size: 18px; line-height: 1; }"
    ".tab-bar { display: flex; background: #0d0d0d; border-bottom: 1px solid #222; }"
    ".tab-button {"
    "  flex: 1; padding: 8px 0; color: #666; font-size: 11px; font-weight: 700;"
    "  background: none; border: none; cursor: pointer; border-bottom: 2px solid transparent;"
    "  letter-spacing: .5px; text-transform: uppercase; transition: all .2s;"
    "}"
    ".tab-button.active { color: #ff4400; border-bottom-color: #ff4400; }"
    ".content-area { padding: 10px; max-height: 340px; overflow-y: auto; }"
    ".option-category {"
    "  color: #ff4400; font-size: 10px; font-weight: 800; letter-spacing: 1.5px;"
    "  margin: 10px 0 5px; text-transform: uppercase;"
    "}"
    ".description { color: #555; font-size: 11px; margin-bottom: 6px; display: block; }"
    ".option-row {"
    "  display: flex; justify-content: space-between; align-items: center;"
    "  padding: 8px 0; border-bottom: 1px solid #1a1a1a;"
    "}"
    ".option-row span { color: #ccc; font-size: 13px; }"
    ".option-row .sub { color: #555; font-size: 11px; }"
    ".switch { position: relative; display: inline-block; width: 44px; height: 24px; }"
    ".switch input { opacity: 0; width: 0; height: 0; }"
    ".slider {"
    "  position: absolute; inset: 0; background: #2a2a2a; border-radius: 24px;"
    "  transition: .3s; cursor: pointer;"
    "}"
    ".slider:before {"
    "  content: ''; position: absolute; height: 18px; width: 18px;"
    "  left: 3px; top: 3px; background: #888; border-radius: 50%; transition: .3s;"
    "}"
    "input:checked + .slider { background: #ff4400; }"
    "input:checked + .slider:before { transform: translateX(20px); background: #fff; }"
    ".tab-content { display: none; }"
    ".tab-content.active { display: block; }"
    "input[type=range] { width: 100%; accent-color: #ff4400; margin: 4px 0; }"
    ".range-value { color: #ff4400; font-size: 11px; font-weight: 700; }"
    "#fov-circle {"
    "  position: fixed; border: 2px solid rgba(255,68,0,0.85);"
    "  border-radius: 50%; pointer-events: none;"
    "  top: 50%; left: 50%; transform: translate(-50%,-50%);"
    "  width: 150px; height: 150px;"
    "}"
    ".badge { background: #ff4400; color: #fff; font-size: 9px; font-weight: 800;"
    "  border-radius: 4px; padding: 1px 4px; margin-left: 6px; vertical-align: middle; }"
    "</style></head><body>"
    "<div id='fov-circle'></div>"
    "<div id='menu-panel'>"
    "  <div id='title-bar'>"
    "    <span>DuyLoc Free Fire Cheat</span>"
    "    <span id='close-btn' onclick='toggleMenu()'>✕</span>"
    "  </div>"
    "  <div class='tab-bar'>"
    "    <button class='tab-button active' onclick=\"openTab('aimbot',this)\">Aimbot</button>"
    "    <button class='tab-button' onclick=\"openTab('visuals',this)\">ESP</button>"
    "    <button class='tab-button' onclick=\"openTab('misc',this)\">Misc</button>"
    "    <button class='tab-button' onclick=\"openTab('settings',this)\">Config</button>"
    "    <button class='tab-button' onclick=\"openTab('bypass',this)\">Bypass</button>"
    "  </div>"
    "  <div class='content-area'>"

    // ── AIMBOT TAB ─────────────────────────────────────────────────────
    "    <div id='aimbot' class='tab-content active'>"
    "      <div class='option-category'>Aimbot</div>"
    "      <span class='description'>Auto-lock on enemy targets.</span>"
    "      <div class='option-row'>"
    "        <span>Aimlock + Headshot<span class='badge'>HOT</span></span>"
    "        <label class='switch'><input type='checkbox' id='aimbot-toggle'"
    "               onchange=\"sendAction('aimbot',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>Show FOV Circle</span>"
    "        <label class='switch'><input type='checkbox' id='fov-toggle' checked"
    "               onchange='toggleFovDisplay()'><span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>FOV Radius</span>"
    "        <div style='width:120px'>"
    "          <input type='range' id='fov-range' min='30' max='500' value='150'"
    "                 oninput=\"updateRangeValue(this,'fov-label','°'); updateFovCircle(this.value); sendAction('fov',this.value)\">"
    "          <span class='range-value' id='fov-label'>150°</span>"
    "        </div>"
    "      </div>"
    "    </div>"

    // ── ESP TAB ───────────────────────────────────────────────────────
    "    <div id='visuals' class='tab-content'>"
    "      <div class='option-category'>ESP / Visuals</div>"
    "      <div class='option-row'>"
    "        <div><span>Player ESP Wallhack</span><br><span class='sub'>See enemies through walls</span></div>"
    "        <label class='switch'><input type='checkbox' id='esp-toggle'"
    "               onchange=\"sendAction('esp',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>Loot ESP</span>"
    "        <label class='switch'><input type='checkbox'"
    "               onchange=\"sendAction('loot_esp',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>Distance Display</span>"
    "        <label class='switch'><input type='checkbox'"
    "               onchange=\"sendAction('distance',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "    </div>"

    // ── MISC TAB ──────────────────────────────────────────────────────
    "    <div id='misc' class='tab-content'>"
    "      <div class='option-category'>Misc</div>"
    "      <div class='option-row'>"
    "        <span>No Recoil</span>"
    "        <label class='switch'><input type='checkbox' id='recoil-toggle'"
    "               onchange=\"sendAction('recoil',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>Speed Hack<span class='badge'>NEW</span></span>"
    "        <label class='switch'><input type='checkbox' id='speed-toggle'"
    "               onchange=\"sendAction('speed',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>Antiban Bypass</span>"
    "        <label class='switch'><input type='checkbox' id='antiban-toggle'"
    "               onchange=\"sendAction('antiban',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "    </div>"

    // ── CONFIG TAB ───────────────────────────────────────────────────
    "    <div id='settings' class='tab-content'>"
    "      <div class='option-category'>Configuration</div>"
    "      <div class='option-row'>"
    "        <span>Speed Multiplier</span>"
    "        <div style='width:120px'>"
    "          <input type='range' id='speed-range' min='10' max='30' value='15'"
    "                 oninput=\"updateRangeValue(this,'speed-label','x'); sendAction('speed_val',(this.value/10).toFixed(1))\">"
    "          <span class='range-value' id='speed-label'>1.5x</span>"
    "        </div>"
    "      </div>"
    "    </div>"

    // ── BYPASS TAB ────────────────────────────────────────────────────
    "    <div id='bypass' class='tab-content'>"
    "      <div class='option-category'>Bypass / Anti-Detect</div>"
    "      <span class='description'>Ẩn dylib & chống quét tiến trình.</span>"

    "      <div class='option-row'>"
    "        <div><span>Dylib Hiding</span><br>"
    "          <span class='sub'>Ẩn khỏi danh sách _dyld</span></div>"
    "        <label class='switch'><input type='checkbox' id='hide-dylib' checked"
    "               onchange=\"sendAction('bp_hide_dylib',this.checked)\">"
    "          <span class='slider'></span></label>"
    "      </div>"

    "      <div class='option-row'>"
    "        <div><span>Stat Hook</span><br>"
    "          <span class='sub'>Ẩn file tweak khỏi stat/access</span></div>"
    "        <label class='switch'><input type='checkbox' id='stat-hook' checked"
    "               onchange=\"sendAction('bp_stat_hook',this.checked)\">"
    "          <span class='slider'></span></label>"
    "      </div>"

    "      <div class='option-row'>"
    "        <div><span>Integrity Bypass</span><br>"
    "          <span class='sub'>Chặn kiểm tra checksum game</span></div>"
    "        <label class='switch'><input type='checkbox' id='integ-bypass' checked"
    "               onchange=\"sendAction('bp_integrity',this.checked)\">"
    "          <span class='slider'></span></label>"
    "      </div>"

    "      <div class='option-row'>"
    "        <div><span>SSL Pinning Bypass</span><br>"
    "          <span class='sub'>Bỏ qua xác thực cert game</span></div>"
    "        <label class='switch'><input type='checkbox'"
    "               onchange=\"sendAction('antiban',this.checked)\">"
    "          <span class='slider'></span></label>"
    "      </div>"

    "      <div class='option-row'>"
    "        <div><span>String Obfuscation</span><br>"
    "          <span class='sub'>Mã hóa XOR key=0x4B</span></div>"
    "        <span style='color:#ff4400;font-size:11px;font-weight:700'>ACTIVE</span>"
    "      </div>"

    "      <div class='option-row'>"
    "        <div><span>Inline Hook Engine</span><br>"
    "          <span class='sub'>MSHookFunction (stat/fopen/dlopen)</span></div>"
    "        <span style='color:#ff4400;font-size:11px;font-weight:700'>ACTIVE</span>"
    "      </div>"

    "      <div style='margin-top:14px;padding-top:10px;border-top:1px solid #2a2a2a'>"
    "        <button id='reset-btn' onclick='doReset()' style='"
    "          width:100%;padding:10px;background:linear-gradient(90deg,#7a0000,#cc0000);"
    "          color:#fff;font-size:13px;font-weight:700;border:none;"
    "          border-radius:8px;cursor:pointer;letter-spacing:.5px;'>"
    "          ⚠ RESET TẤT CẢ CẤU HÌNH"
    "        </button>"
    "        <span id='reset-msg' style='display:none;color:#ff4400;"
    "          font-size:11px;margin-top:6px;text-align:center;display:block'></span>"
    "      </div>"
    "    </div>"

    "  </div>"
    "</div>"

    "<script>"
    "function sendAction(f,v){"
    "  window.webkit.messageHandlers.cheat.postMessage({feature:f,value:String(v)});"
    "}"
    "var menuPanel=document.getElementById('menu-panel');"
    "var fovCircle=document.getElementById('fov-circle');"
    "function toggleFovDisplay(){"
    "  fovCircle.style.display=document.getElementById('fov-toggle').checked?'block':'none';"
    "}"
    "function updateFovCircle(val){"
    "  fovCircle.style.width=val+'px';"
    "  fovCircle.style.height=val+'px';"
    "}"
    "function toggleMenu(){"
    "  menuPanel.style.display=(menuPanel.style.display==='none')?'block':'none';"
    "}"
    "function openTab(id,btn){"
    "  var cs=document.getElementsByClassName('tab-content');"
    "  for(var i=0;i<cs.length;i++)cs[i].classList.remove('active');"
    "  var bs=document.getElementsByClassName('tab-button');"
    "  for(var i=0;i<bs.length;i++)bs[i].classList.remove('active');"
    "  document.getElementById(id).classList.add('active');"
    "  btn.classList.add('active');"
    "}"
    "function updateRangeValue(s,labelId,suffix){"
    "  document.getElementById(labelId).innerText=s.value+suffix;"
    "}"
    "var isDragging=false,startX,startY,initL,initT;"
    "document.getElementById('title-bar').addEventListener('touchstart',function(e){"
    "  isDragging=true;"
    "  var t=e.touches[0]; startX=t.clientX; startY=t.clientY;"
    "  initL=menuPanel.offsetLeft; initT=menuPanel.offsetTop;"
    "  e.preventDefault();"
    "},{passive:false});"
    "document.addEventListener('touchmove',function(e){"
    "  if(!isDragging)return;"
    "  var t=e.touches[0];"
    "  menuPanel.style.left=(initL+t.clientX-startX)+'px';"
    "  menuPanel.style.top=(initT+t.clientY-startY)+'px';"
    "  e.preventDefault();"
    "},{passive:false});"
    "document.addEventListener('touchend',function(){isDragging=false;});"
    "function doReset(){"
    "  var btn=document.getElementById('reset-btn');"
    "  var msg=document.getElementById('reset-msg');"
    "  btn.disabled=true; btn.innerText='Đang reset...';"
    "  sendAction('reset_config','true');"
    "  setTimeout(function(){"
    "    var sc=function(id,v){var e=document.getElementById(id);if(e)e.checked=v;};"
    "    sc('aimbot-toggle',false); sc('esp-toggle',false);"
    "    sc('recoil-toggle',false); sc('speed-toggle',false);"
    "    sc('antiban-toggle',false); sc('hide-dylib',true);"
    "    sc('stat-hook',true); sc('integ-bypass',true);"
    "    var fr=document.getElementById('fov-range');"
    "    if(fr){fr.value=150;updateRangeValue(fr,'fov-label','°');updateFovCircle(150);}"
    "    var sr=document.getElementById('speed-range');"
    "    if(sr){sr.value=15;updateRangeValue(sr,'speed-label','x');}"
    "    btn.disabled=false; btn.innerText='⚠ RESET TẤT CẢ CẤU HÌNH';"
    "    msg.style.display='block'; msg.innerText='✓ Đã reset về mặc định!';"
    "    setTimeout(function(){msg.style.display='none';},2500);"
    "  },300);"
    "}"
    "</script>"
    "</body></html>";
}

// ─── DuyLocMenuController implementation ─────────────────────────────────────
// Static storage so %ctor can pass version info to the controller without
// creating UI too early (UI is only created in applicationDidFinishLaunching).
static NSString       *g_detectedVer    = nil;
static const FFOffsets *g_detectedOffsets = NULL;

@implementation DuyLocMenuController {
    UIWindow  *_overlayWindow;
    WKWebView *_webView;
    UIButton  *_toggleButton;
    BOOL       _menuVisible;
    BOOL       _webViewReady;   // set to YES in webView:didFinishNavigation:
}

+ (instancetype)sharedInstance {
    static DuyLocMenuController *inst;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ inst = [self new]; });
    return inst;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    [self _buildOverlay];
    return self;
}

- (void)_buildOverlay {
    CGRect screen = [UIScreen mainScreen].bounds;

    // ── Create the overlay window ────────────────────────────────────────────
    // iOS 13+: UIWindow must be tied to a UIWindowScene or it stays invisible.
    DuyLocPassthroughWindow *ptWin = nil;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability"
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = nil;
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (s.activationState == UISceneActivationStateForegroundActive
                && [s isKindOfClass:[UIWindowScene class]]) {
                scene = (UIWindowScene *)s;
                break;
            }
        }
        if (!scene) {
            // Fallback: grab any connected scene
            for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
                if ([s isKindOfClass:[UIWindowScene class]]) {
                    scene = (UIWindowScene *)s;
                    break;
                }
            }
        }
        if (scene) {
            ptWin = [[DuyLocPassthroughWindow alloc] initWithWindowScene:scene];
        }
    }
#pragma clang diagnostic pop
    if (!ptWin) {
        // iOS 12 fallback
        ptWin = [[DuyLocPassthroughWindow alloc] initWithFrame:screen];
    }

    ptWin.menuVisible = NO;
    _overlayWindow = ptWin;
    _overlayWindow.windowLevel = UIWindowLevelAlert + 100;
    _overlayWindow.backgroundColor = [UIColor clearColor];
    _overlayWindow.userInteractionEnabled = YES;

    // A rootViewController is required on all iOS versions for the window to
    // render its subviews and handle rotation correctly.
    UIViewController *rootVC = [UIViewController new];
    rootVC.view.backgroundColor = [UIColor clearColor];
    rootVC.view.frame = screen;
    _overlayWindow.rootViewController = rootVC;
    _overlayWindow.hidden = NO;

    // ── WebView (full-screen, transparent) ───────────────────────────────────
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.allowsInlineMediaPlayback = YES;
    [config.userContentController addScriptMessageHandler:self name:@"cheat"];

    _webView = [[WKWebView alloc] initWithFrame:screen configuration:config];
    _webView.opaque = NO;
    _webView.backgroundColor = [UIColor clearColor];
    _webView.scrollView.backgroundColor = [UIColor clearColor];
    _webView.navigationDelegate = self;
    _webView.userInteractionEnabled = YES;
    _webView.scrollView.scrollEnabled = NO;

    [_webView loadHTMLString:menuHTML() baseURL:nil];
    [rootVC.view addSubview:_webView];

    // ── Floating toggle button ────────────────────────────────────────────────
    _toggleButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _toggleButton.frame = CGRectMake(screen.size.width - 64, 80, 54, 54);
    _toggleButton.backgroundColor = [UIColor colorWithRed:1.0 green:0.267 blue:0 alpha:0.92];
    _toggleButton.layer.cornerRadius = 27;
    _toggleButton.layer.shadowColor  = [UIColor colorWithRed:1.0 green:0.267 blue:0 alpha:1].CGColor;
    _toggleButton.layer.shadowRadius = 8;
    _toggleButton.layer.shadowOpacity = 0.6;
    _toggleButton.layer.shadowOffset  = CGSizeMake(0, 3);
    [_toggleButton setTitle:@"🔥" forState:UIControlStateNormal];
    _toggleButton.titleLabel.font = [UIFont systemFontOfSize:24];
    [_toggleButton addTarget:self action:@selector(_toggleMenu)
            forControlEvents:UIControlEventTouchUpInside];

    [rootVC.view addSubview:_toggleButton];
    [self _setMenuVisible:NO];
}

- (void)_toggleMenu { [self _setMenuVisible:!_menuVisible]; }

- (void)_setMenuVisible:(BOOL)visible {
    _menuVisible = visible;
    // Sync the passthrough window so touches reach the game when menu is closed
    if ([_overlayWindow isKindOfClass:[DuyLocPassthroughWindow class]]) {
        ((DuyLocPassthroughWindow *)_overlayWindow).menuVisible = visible;
    }
    NSString *js = visible ? @"menuPanel.style.display='block';"
                           : @"menuPanel.style.display='none';";
    [_webView evaluateJavaScript:js completionHandler:nil];
}

- (void)showMenu { [self _setMenuVisible:YES]; }
- (void)hideMenu { [self _setMenuVisible:NO];  }

// Injects the detected game version + offset status into the menu title bar.
// Safe to call before the page loads — will be called again from didFinishNavigation.
- (void)_injectVersionLabel:(NSString *)ver offsetTable:(const FFOffsets *)o {
    // Store for later in case the WebView isn't ready yet
    g_detectedVer     = ver;
    g_detectedOffsets = o;
    if (!_webViewReady) return;   // didFinishNavigation will call us again

    NSString *tableVer = o ? [NSString stringWithUTF8String:o->version_str] : @"unknown";
    BOOL exact  = o && strcmp(o->version_str, [ver UTF8String]) == 0;
    NSString *badge = exact ? @"✓" : @"~";
    NSString *escaped = [tableVer stringByReplacingOccurrencesOfString:@"'" withString:@"\\'"];
    NSString *js = [NSString stringWithFormat:
        @"(function(){"
         "var e=document.getElementById('ver-badge');"
         "if(e)e.remove();"        // remove stale badge on re-inject
         "var tb=document.getElementById('title-bar');"
         "if(!tb)return;"
         "var sub=document.createElement('span');"
         "sub.id='ver-badge';"
         "sub.style.cssText='font-size:10px;font-weight:400;opacity:.75;margin-left:8px;';"
         "sub.innerText='FF v%@ [table %@%@]';"
         "tb.querySelector('span:first-child').appendChild(sub);"
         "})()",
        ver, badge, escaped];
    [_webView evaluateJavaScript:js completionHandler:nil];
}

// ─── WKNavigationDelegate ─────────────────────────────────────────────────────
// Called after the HTML page is fully loaded — safe to run JavaScript now.
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    _webViewReady = YES;

    // 1. Inject version badge (deferred from _injectVersionLabel if called early)
    if (g_detectedVer) {
        [self _injectVersionLabel:g_detectedVer offsetTable:g_detectedOffsets];
    }

    // 2. Đồng bộ trạng thái checkbox/slider với giá trị đã lưu trong config
    //    → Người dùng thấy đúng trạng thái sau khi reload/mở lại game
    NSString *syncJS = DL_BuildSyncJS(
        g_aimlockEnabled, g_espEnabled, g_noRecoilEnabled,
        g_speedHackEnabled, g_antibanEnabled,
        g_fovSize, g_speedMultiplier,
        g_bypassDylibHide, g_bypassStatHook, g_bypassIntegrity
    );
    [_webView evaluateJavaScript:syncJS completionHandler:nil];

    // 3. Tự động áp dụng các tính năng đang bật
    if (g_aimlockEnabled)   [self _applyAimlock];
    if (g_espEnabled)       [self _applyESP];
    if (g_noRecoilEnabled)  [self _applyNoRecoil];
    if (g_speedHackEnabled) [self _applySpeedHack];
}

// ─── WKScriptMessageHandler ───────────────────────────────────────────────────
- (void)userContentController:(WKUserContentController *)controller
       didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.name isEqualToString:@"cheat"]) return;
    NSDictionary *body = message.body;
    NSString *feature  = body[@"feature"];
    NSString *value    = body[@"value"];
    BOOL boolVal = [value isEqualToString:@"true"];

    NSLog(@"[DuyLoc-FF] Feature: %@ = %@", feature, value);

    if ([feature isEqualToString:@"aimbot"]) {
        g_aimlockEnabled = boolVal;
        DL_SaveBool(@"FF_Aimbot", boolVal);
        [self _applyAimlock];
    } else if ([feature isEqualToString:@"esp"]) {
        g_espEnabled = boolVal;
        DL_SaveBool(@"FF_Wallhack", boolVal);
        [self _applyESP];
    } else if ([feature isEqualToString:@"loot_esp"]) {
        DL_SaveBool(@"FF_LootESP", boolVal);
    } else if ([feature isEqualToString:@"distance"]) {
        DL_SaveBool(@"FF_Distance", boolVal);
    } else if ([feature isEqualToString:@"recoil"]) {
        g_noRecoilEnabled = boolVal;
        DL_SaveBool(@"FF_NoRecoil", boolVal);
        [self _applyNoRecoil];
    } else if ([feature isEqualToString:@"speed"]) {
        g_speedHackEnabled = boolVal;
        DL_SaveBool(@"FF_SpeedHack", boolVal);
        [self _applySpeedHack];
    } else if ([feature isEqualToString:@"speed_val"]) {
        g_speedMultiplier = [value floatValue];
        DL_SaveFloat(@"FF_SpeedMult", g_speedMultiplier);
        if (g_speedHackEnabled) [self _applySpeedHack];
    } else if ([feature isEqualToString:@"antiban"]) {
        g_antibanEnabled = boolVal;
        DL_SaveBool(@"FF_Antiban", boolVal);
    } else if ([feature isEqualToString:@"fov"]) {
        g_fovSize = [value floatValue];
        DL_SaveFloat(@"FF_FovSize", g_fovSize);

    // ── Bypass controls ───────────────────────────────────────────────────────
    } else if ([feature isEqualToString:@"bp_hide_dylib"]) {
        g_bypassDylibHide = boolVal;
        DL_SaveBool(@"FF_BP_DylibHide", boolVal);
        if (boolVal) DL_HideDylib();
        char *tag = DL_STR(0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16);
        NSLog(@"%s DylibHide: %@", tag, boolVal ? @"ON" : @"OFF");
        DL_FREE(tag);

    } else if ([feature isEqualToString:@"bp_stat_hook"]) {
        g_bypassStatHook = boolVal;
        DL_SaveBool(@"FF_BP_StatHook", boolVal);
        if (boolVal) DL_InstallMSHooks();
        char *tag = DL_STR(0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16);
        NSLog(@"%s StatHook: %@", tag, boolVal ? @"ON" : @"OFF");
        DL_FREE(tag);

    } else if ([feature isEqualToString:@"bp_integrity"]) {
        g_bypassIntegrity = boolVal;
        DL_SaveBool(@"FF_BP_Integrity", boolVal);
        char *tag = DL_STR(0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16);
        NSLog(@"%s IntegrityBypass: %@", tag, boolVal ? @"ON" : @"OFF");
        DL_FREE(tag);

    // ── Reset toàn bộ config về mặc định ─────────────────────────────────────
    } else if ([feature isEqualToString:@"reset_config"]) {
        DL_ResetConfig(
            &g_aimlockEnabled, &g_espEnabled, &g_noRecoilEnabled,
            &g_speedHackEnabled, &g_antibanEnabled,
            &g_fovSize, &g_speedMultiplier,
            &g_bypassDylibHide, &g_bypassStatHook, &g_bypassIntegrity
        );
        // Tắt tất cả tính năng đang chạy
        [self _applyAimlock];
        [self _applyESP];
        [self _applyNoRecoil];
        [self _applySpeedHack];
        char *tag = DL_STR(0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16);
        NSLog(@"%s Config reset to defaults.", tag);
        DL_FREE(tag);
    }
}

// ─── Feature application helpers ─────────────────────────────────────────────

// Aimlock: NOP spread + FOV check; write head-bone index (5) into bone selector
- (void)_applyAimlock {
    uintptr_t base = FFGetBaseAddress();
    if (base == 0) { NSLog(@"[DuyLoc-FF] Base not found"); return; }
    const FFOffsets *o = FFGetOffsets();
    if (!o) { NSLog(@"[DuyLoc-FF] No offset table for this version"); return; }

    if (g_aimlockEnabled) {
        FFPatchMemory(base + o->aimlock_spread,    kNOP, sizeof(kNOP));
        FFPatchMemory(base + o->aimlock_fov_check, kNOP, sizeof(kNOP));
        static const uint8_t headBone[] = {0x05, 0x00, 0x00, 0x00};
        FFPatchMemory(base + o->aimlock_bone, headBone, sizeof(headBone));
        NSLog(@"[DuyLoc-FF] Aimlock ON  (v%s, base: 0x%lx)", o->version_str, base);
    } else {
        NSLog(@"[DuyLoc-FF] Aimlock OFF (v%s)", o->version_str);
    }
}

// No Recoil: zero vertical + horizontal accumulator; NOP camera-shake on fire
- (void)_applyNoRecoil {
    uintptr_t base = FFGetBaseAddress();
    if (base == 0) return;
    const FFOffsets *o = FFGetOffsets();
    if (!o) return;

    if (g_noRecoilEnabled) {
        FFPatchMemory(base + o->recoil_vertical,   kZeroRet, sizeof(kZeroRet));
        FFPatchMemory(base + o->recoil_horizontal, kZeroRet, sizeof(kZeroRet));
        FFPatchMemory(base + o->recoil_anim,       kNOP,     sizeof(kNOP));
        NSLog(@"[DuyLoc-FF] NoRecoil ON  (v%s)", o->version_str);
    } else {
        NSLog(@"[DuyLoc-FF] NoRecoil OFF (v%s)", o->version_str);
    }
}

// ESP: disable occlusion culling flag + open all render layers
- (void)_applyESP {
    uintptr_t base = FFGetBaseAddress();
    if (base == 0) return;
    const FFOffsets *o = FFGetOffsets();
    if (!o) return;

    if (g_espEnabled) {
        static const uint8_t enable[]    = {0x01, 0x00, 0x00, 0x00};
        static const uint8_t allLayers[] = {0xFF, 0xFF, 0xFF, 0xFF};
        FFPatchMemory(base + o->esp_culling_flag, enable,    sizeof(enable));
        FFPatchMemory(base + o->esp_layer_mask,   allLayers, sizeof(allLayers));
        NSLog(@"[DuyLoc-FF] ESP ON  (v%s)", o->version_str);
    } else {
        static const uint8_t disable[]       = {0x00, 0x00, 0x00, 0x00};
        static const uint8_t defaultLayers[] = {0xFF, 0x7F, 0x40, 0x00};
        FFPatchMemory(base + o->esp_culling_flag, disable,       sizeof(disable));
        FFPatchMemory(base + o->esp_layer_mask,   defaultLayers, sizeof(defaultLayers));
        NSLog(@"[DuyLoc-FF] ESP OFF (v%s)", o->version_str);
    }
}

// Speed hack: write g_speedMultiplier float into move-speed + anim-speed fields
- (void)_applySpeedHack {
    uintptr_t base = FFGetBaseAddress();
    if (base == 0) return;
    const FFOffsets *o = FFGetOffsets();
    if (!o) return;

    if (g_speedHackEnabled) {
        float mult = g_speedMultiplier;
        FFPatchMemory(base + o->speed_move_mult, (const uint8_t *)&mult, sizeof(float));
        FFPatchMemory(base + o->speed_anim_mult, (const uint8_t *)&mult, sizeof(float));
        NSLog(@"[DuyLoc-FF] SpeedHack ON  %.1fx (v%s)", mult, o->version_str);
    } else {
        float def = 1.0f;
        FFPatchMemory(base + o->speed_move_mult, (const uint8_t *)&def, sizeof(float));
        FFPatchMemory(base + o->speed_anim_mult, (const uint8_t *)&def, sizeof(float));
        NSLog(@"[DuyLoc-FF] SpeedHack OFF (v%s)", o->version_str);
    }
}

@end

// ─── Logos hooks — Free Fire (UnityAppController) ─────────────────────────────

%hook UnityAppController

// Called when Free Fire finishes launching – inject our overlay after a short
// delay so Unity's own window infrastructure is fully set up first.
- (void)applicationDidFinishLaunching:(UIApplication *)application {
    %orig;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        NSLog(@"[DuyLoc-FF] Injecting overlay into Free Fire...");
        DuyLocMenuController *ctrl = [DuyLocMenuController sharedInstance];
        // Pass version info (cached by %ctor) to the controller
        if (g_detectedVer) {
            [ctrl _injectVersionLabel:g_detectedVer offsetTable:g_detectedOffsets];
        }
    });
}

// Called every time the game comes to foreground – ensure overlay is visible
- (void)applicationDidBecomeActive:(UIApplication *)application {
    %orig;
    // Do NOT recreate — singleton already exists; just bring the window to front
    dispatch_async(dispatch_get_main_queue(), ^{
        [DuyLocMenuController sharedInstance];
    });
}

%end

// ─── Integrity check bypass — hook NSData file reading ────────────────────────
// Khi game đọc file nhị phân để tính checksum, ta trả về nil nếu đường dẫn
// chứa các thành phần nhạy cảm (GameAssembly, _CodeSignature, v.v.).
%hook NSData

+ (instancetype)dataWithContentsOfFile:(NSString *)path {
    if (g_bypassIntegrity && DL_ShouldBlockIntegrityPath(path)) {
        return nil;
    }
    return %orig;
}

+ (instancetype)dataWithContentsOfFile:(NSString *)path
                               options:(NSDataReadingOptions)mask
                                 error:(NSError **)errorPtr {
    if (g_bypassIntegrity && DL_ShouldBlockIntegrityPath(path)) {
        if (errorPtr) *errorPtr = nil;
        return nil;
    }
    return %orig;
}

- (instancetype)initWithContentsOfFile:(NSString *)path {
    if (g_bypassIntegrity && DL_ShouldBlockIntegrityPath(path)) {
        return nil;
    }
    return %orig;
}

%end

// ─── NSFileManager jailbreak file hiding ──────────────────────────────────────
// Ẩn sự tồn tại của các file/thư mục jailbreak khi game gọi fileExistsAtPath:.
%hook NSFileManager

- (BOOL)fileExistsAtPath:(NSString *)path {
    if (g_bypassStatHook && DL_ShouldBlockIntegrityPath(path)) return NO;
    const char *cp = [path UTF8String];
    if (cp && _dl_should_hide_path(cp)) return NO;
    return %orig;
}

- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDirectory {
    if (g_bypassStatHook && DL_ShouldBlockIntegrityPath(path)) return NO;
    const char *cp = [path UTF8String];
    if (cp && _dl_should_hide_path(cp)) return NO;
    return %orig;
}

%end

// ─── SSL pinning bypass (antiban) ─────────────────────────────────────────────
// The correct hook point is the URLSession delegate method that receives the
// server challenge, NOT NSURLAuthenticationChallenge's proposedCredential
// (which is read-only and doesn't influence whether the challenge is accepted).
%hook NSURLSession

- (void)URLSession:(NSURLSession *)session
didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))handler {
    if (g_antibanEnabled &&
        [challenge.protectionSpace.authenticationMethod
         isEqualToString:NSURLAuthenticationMethodServerTrust]) {
        // Accept any certificate — suppresses SSL-pinning rejections
        NSURLCredential *cred =
            [NSURLCredential credentialForTrust:challenge.protectionSpace.serverTrust];
        handler(NSURLSessionAuthChallengeUseCredential, cred);
    } else {
        %orig;
    }
}

%end

// ─── Constructor ──────────────────────────────────────────────────────────────
// %ctor runs at dylib load time — BEFORE UIApplication is ready.
// We must NOT touch UIKit here.  Only log + cache version info.
// The UI is built lazily: the UnityAppController hook fires it, and as a
// safety net we also listen for UIApplicationDidBecomeActiveNotification so
// the menu appears even if the Logos hook on UnityAppController doesn't match.
%ctor {
    NSString *bundleID  = [[NSBundle mainBundle] bundleIdentifier];
    NSString *bundleVer = [[NSBundle mainBundle]
                           objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?";
    NSArray  *ffBundles = @[FF_BUNDLE_GLOBAL, FF_BUNDLE_MAX, FF_BUNDLE_LITE];

    // ── §7 Bundle ID guard — thoát ngay nếu không phải Free Fire ─────────────
    if (![ffBundles containsObject:bundleID]) {
        return;
    }

    // ── §8 Khởi động toàn bộ bypass layer trước mọi thao tác khác ────────────
    DL_BypassInit();

    // ── §9 Khôi phục cấu hình đã lưu từ lần chạy trước ──────────────────────
    DL_RestoreConfig(
        &g_aimlockEnabled, &g_espEnabled, &g_noRecoilEnabled,
        &g_speedHackEnabled, &g_antibanEnabled,
        &g_fovSize, &g_speedMultiplier,
        &g_bypassDylibHide, &g_bypassStatHook, &g_bypassIntegrity
    );

    // Resolve + cache offset table — no UI, no UIKit touches
    const FFOffsets *o = FFGetOffsets();
    g_detectedVer     = bundleVer;
    g_detectedOffsets = o;

    {
        char *tag = DL_STR(0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16); // "[DuyLoc]"
        if (o) {
            NSLog(@"%s Loaded %@ v%@ — offsets: v%s", tag, bundleID, bundleVer, o->version_str);
        } else {
            NSLog(@"%s Loaded %@ v%@ — WARNING: no offset table", tag, bundleID, bundleVer);
        }
        DL_FREE(tag);
    }

    // ── Fallback: create the overlay on the first UIApplicationDidBecomeActive
    // notification.  This fires whether or not the UnityAppController Logos
    // hook was matched, so the menu always appears after the game is ready.
    __block id observer = [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
            // Remove observer so we only create the overlay once
            [[NSNotificationCenter defaultCenter] removeObserver:observer];
            observer = nil;

            // Small delay — let the game's own windows settle first
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                NSLog(@"[DuyLoc-FF] (notification path) building overlay…");
                DuyLocMenuController *ctrl = [DuyLocMenuController sharedInstance];
                if (g_detectedVer) {
                    [ctrl _injectVersionLabel:g_detectedVer offsetTable:g_detectedOffsets];
                }
            });
        }];
}
