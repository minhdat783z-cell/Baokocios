#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <Foundation/Foundation.h>
#import <substrate.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <dlfcn.h>
#include "bypass.h"

// ─── Feature flags ───────────────────────────────────────────────────────────
static BOOL g_aimlockEnabled  = NO;
static BOOL g_espEnabled      = NO;
static BOOL g_noRecoilEnabled = NO;
static BOOL g_antibanEnabled  = NO;
static float g_fovSize        = 150.0f;

// ─── Bypass feature flags ────────────────────────────────────────────────────
static BOOL g_bypassDylibHide = YES;
static BOOL g_bypassStatHook  = YES;
static BOOL g_bypassIntegrity = YES;

// ─── Forward declarations ─────────────────────────────────────────────────────
@interface DuyLocMenuController : NSObject <WKNavigationDelegate, WKScriptMessageHandler>
+ (instancetype)sharedInstance;
- (void)showMenu;
- (void)hideMenu;
@end

// ─── HTML/CSS/JS menu template ────────────────────────────────────────────────
static NSString *menuHTML() {
    return @"<!DOCTYPE html>"
    "<html><head><meta name='viewport' content='width=device-width,initial-scale=1'>"
    "<style>"
    "* { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, sans-serif; }"
    "body { background: transparent; }"
    "#menu-panel {"
    "  position: fixed; top: 60px; left: 10px; width: 300px;"
    "  background: rgba(15,15,20,0.95); border: 1px solid #333;"
    "  border-radius: 12px; overflow: hidden; user-select: none;"
    "  box-shadow: 0 8px 32px rgba(0,0,0,0.6);"
    "}"
    "#title-bar {"
    "  background: linear-gradient(90deg,#e00,#900);"
    "  color: #fff; font-weight: 700; font-size: 14px;"
    "  padding: 10px 14px; display: flex; justify-content: space-between; align-items: center;"
    "  cursor: move;"
    "}"
    "#close-btn { cursor: pointer; font-size: 18px; line-height: 1; }"
    ".tab-bar {"
    "  display: flex; background: #111;"
    "}"
    ".tab-button {"
    "  flex: 1; padding: 8px 0; color: #aaa; font-size: 12px; font-weight: 600;"
    "  background: none; border: none; cursor: pointer; border-bottom: 2px solid transparent;"
    "  transition: all .2s;"
    "}"
    ".tab-button.active { color: #e00; border-bottom-color: #e00; }"
    ".content-area { padding: 10px; max-height: 320px; overflow-y: auto; }"
    ".option-category {"
    "  color: #e00; font-size: 11px; font-weight: 700; letter-spacing: 1px;"
    "  margin: 8px 0 6px; text-transform: uppercase;"
    "}"
    ".description { color: #666; font-size: 11px; margin-bottom: 6px; display: block; }"
    ".option-row {"
    "  display: flex; justify-content: space-between; align-items: center;"
    "  padding: 7px 0; border-bottom: 1px solid #1e1e1e;"
    "}"
    ".option-row span { color: #ddd; font-size: 13px; }"
    ".switch { position: relative; display: inline-block; width: 44px; height: 24px; }"
    ".switch input { opacity: 0; width: 0; height: 0; }"
    ".slider {"
    "  position: absolute; inset: 0; background: #333; border-radius: 24px;"
    "  transition: .3s; cursor: pointer;"
    "}"
    ".slider:before {"
    "  content: ''; position: absolute; height: 18px; width: 18px;"
    "  left: 3px; top: 3px; background: #fff; border-radius: 50%; transition: .3s;"
    "}"
    "input:checked + .slider { background: #e00; }"
    "input:checked + .slider:before { transform: translateX(20px); }"
    ".tab-content { display: none; }"
    ".tab-content.active { display: block; }"
    "input[type=range] { width: 100%; accent-color: #e00; }"
    ".range-value { color: #e00; font-size: 12px; }"
    "#fov-circle {"
    "  position: fixed; border: 2px solid rgba(255,50,50,0.8);"
    "  border-radius: 50%; pointer-events: none;"
    "  top: 50%; left: 50%; transform: translate(-50%,-50%);"
    "  width: 150px; height: 150px;"
    "}"
    "</style></head><body>"
    "<div id='fov-circle'></div>"
    "<div id='menu-panel'>"
    "  <div id='title-bar'>"
    "    <span>DuyLoc iOS Cheat</span>"
    "    <span id='close-btn' onclick='toggleMenu()'>✕</span>"
    "  </div>"
    "  <div class='tab-bar'>"
    "    <button class='tab-button active' onclick=\"openTab('aimbot',this)\">Aimbot</button>"
    "    <button class='tab-button' onclick=\"openTab('visuals',this)\">Visuals</button>"
    "    <button class='tab-button' onclick=\"openTab('misc',this)\">Misc</button>"
    "    <button class='tab-button' onclick=\"openTab('settings',this)\">Settings</button>"
    "    <button class='tab-button' onclick=\"openTab('bypass',this)\">Bypass</button>"
    "  </div>"
    "  <div class='content-area'>"
    "    <div id='aimbot' class='tab-content active'>"
    "      <div class='option-category'>Aimbot Features</div>"
    "      <span class='description'>Automatically lock on enemies.</span>"
    "      <div class='option-row'>"
    "        <span>Aimlock + Headshot</span>"
    "        <label class='switch'><input type='checkbox' onchange=\"sendAction('aimbot',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>Show FOV Circle</span>"
    "        <label class='switch'><input type='checkbox' id='fov-toggle' checked onchange='toggleFovDisplay()'><span class='slider'></span></label>"
    "      </div>"
    "    </div>"
    "    <div id='visuals' class='tab-content'>"
    "      <div class='option-category'>Visuals</div>"
    "      <div class='option-row'>"
    "        <span>ESP Wallhack</span>"
    "        <label class='switch'><input type='checkbox' id='esp-toggle' onchange=\"sendAction('esp',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "    </div>"
    "    <div id='misc' class='tab-content'>"
    "      <div class='option-category'>Misc</div>"
    "      <div class='option-row'>"
    "        <span>No Recoil</span>"
    "        <label class='switch'><input type='checkbox' id='recoil-toggle' onchange=\"sendAction('recoil',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>Antiban Bypass</span>"
    "        <label class='switch'><input type='checkbox' id='antiban-toggle' onchange=\"sendAction('antiban',this.checked)\"><span class='slider'></span></label>"
    "      </div>"
    "    </div>"
    "    <div id='settings' class='tab-content'>"
    "      <div class='option-category'>Settings</div>"
    "      <div class='option-row'>"
    "        <span>FOV Size</span>"
    "        <div style='width:110px'>"
    "          <input type='range' id='fov-range' min='30' max='500' value='150'"
    "                 oninput=\"updateRangeValue(this); sendAction('fov',this.value)\">"
    "          <span class='range-value' id='fov-label'>150.0°</span>"
    "        </div>"
    "      </div>"
    "    </div>"
    "    <div id='bypass' class='tab-content'>"
    "      <div class='option-category'>Bypass / Anti-Detect</div>"
    "      <span class='description'>Ẩn dylib & chống quét tiến trình.</span>"
    "      <div class='option-row'>"
    "        <div><span>Dylib Hiding</span><br>"
    "          <span style='color:#666;font-size:11px'>Ẩn khỏi _dyld image list</span></div>"
    "        <label class='switch'><input type='checkbox' checked"
    "               onchange=\"sendAction('bp_hide_dylib',this.checked)\">"
    "          <span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <div><span>Stat / fopen Hook</span><br>"
    "          <span style='color:#666;font-size:11px'>Ẩn file tweak khỏi game scanner</span></div>"
    "        <label class='switch'><input type='checkbox' checked"
    "               onchange=\"sendAction('bp_stat_hook',this.checked)\">"
    "          <span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <div><span>Integrity Bypass</span><br>"
    "          <span style='color:#666;font-size:11px'>Chặn kiểm tra checksum</span></div>"
    "        <label class='switch'><input type='checkbox' checked"
    "               onchange=\"sendAction('bp_integrity',this.checked)\">"
    "          <span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <div><span>SSL Pinning Bypass</span></div>"
    "        <label class='switch'><input type='checkbox'"
    "               onchange=\"sendAction('antiban',this.checked)\">"
    "          <span class='slider'></span></label>"
    "      </div>"
    "      <div class='option-row'>"
    "        <span>XOR Obfuscation (key=0x4B)</span>"
    "        <span style='color:#e00;font-size:11px;font-weight:700'>ON</span>"
    "      </div>"
    "      <div style='margin-top:14px;padding-top:10px;border-top:1px solid #2a2a2a'>"
    "        <button id='reset-btn' onclick='doReset()' style='"
    "          width:100%;padding:10px;background:linear-gradient(90deg,#7a0000,#cc0000);"
    "          color:#fff;font-size:13px;font-weight:700;border:none;"
    "          border-radius:8px;cursor:pointer;'>"
    "          ⚠ RESET TẤT CẢ CẤU HÌNH"
    "        </button>"
    "        <span id='reset-msg' style='color:#e00;font-size:11px;"
    "          margin-top:6px;text-align:center;display:none'></span>"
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
    "function updateFovSize(v){fovCircle.style.width=v+'px';fovCircle.style.height=v+'px';}"
    "function toggleFovDisplay(){"
    "  var c=document.getElementById('fov-toggle').checked;"
    "  fovCircle.style.display=c?'block':'none';"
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
    "function updateRangeValue(s){"
    "  document.getElementById('fov-label').innerText=s.value+'.0°';"
    "}"
    "var isDragging=false,startX,startY,initL,initT;"
    "document.getElementById('title-bar').addEventListener('touchstart',function(e){"
    "  isDragging=true;"
    "  var t=e.touches[0];"
    "  startX=t.clientX; startY=t.clientY;"
    "  initL=menuPanel.offsetLeft; initT=menuPanel.offsetTop;"
    "});"
    "document.addEventListener('touchmove',function(e){"
    "  if(!isDragging)return;"
    "  var t=e.touches[0];"
    "  menuPanel.style.left=(initL+t.clientX-startX)+'px';"
    "  menuPanel.style.top=(initT+t.clientY-startY)+'px';"
    "});"
    "document.addEventListener('touchend',function(){isDragging=false;});"
    "function doReset(){"
    "  var btn=document.getElementById('reset-btn');"
    "  var msg=document.getElementById('reset-msg');"
    "  btn.disabled=true; btn.innerText='Đang reset...';"
    "  sendAction('reset_config','true');"
    "  setTimeout(function(){"
    "    var sc=function(id,v){var e=document.getElementById(id);if(e)e.checked=v;};"
    "    sc('aimbot-toggle',false); sc('esp-toggle',false);"
    "    sc('recoil-toggle',false); sc('antiban-toggle',false);"
    "    sc('hide-dylib',true); sc('stat-hook',true); sc('integ-bypass',true);"
    "    var fr=document.getElementById('fov-range');"
    "    if(fr){fr.value=150;}"
    "    btn.disabled=false; btn.innerText='⚠ RESET TẤT CẢ CẤU HÌNH';"
    "    msg.style.display='block'; msg.innerText='✓ Đã reset về mặc định!';"
    "    setTimeout(function(){msg.style.display='none';},2500);"
    "  },300);"
    "}"
    "</script>"
    "</body></html>";
}

// ─── DuyLocMenuController implementation ─────────────────────────────────────
@implementation DuyLocMenuController {
    UIWindow      *_overlayWindow;
    WKWebView     *_webView;
    UIButton      *_toggleButton;
    BOOL           _menuVisible;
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

    _overlayWindow = [[UIWindow alloc] initWithFrame:screen];
    _overlayWindow.windowLevel = UIWindowLevelAlert + 100;
    _overlayWindow.backgroundColor = [UIColor clearColor];
    _overlayWindow.userInteractionEnabled = YES;
    _overlayWindow.hidden = NO;

    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.allowsInlineMediaPlayback = YES;
    [config.userContentController addScriptMessageHandler:self name:@"cheat"];

    _webView = [[WKWebView alloc] initWithFrame:screen configuration:config];
    _webView.opaque = NO;
    _webView.backgroundColor = [UIColor clearColor];
    _webView.scrollView.backgroundColor = [UIColor clearColor];
    _webView.navigationDelegate = self;
    _webView.userInteractionEnabled = YES;

    [_webView loadHTMLString:menuHTML() baseURL:nil];
    [_overlayWindow addSubview:_webView];

    _toggleButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _toggleButton.frame = CGRectMake(screen.size.width - 60, 80, 50, 50);
    _toggleButton.backgroundColor = [UIColor colorWithRed:0.87 green:0 blue:0 alpha:0.9];
    _toggleButton.layer.cornerRadius = 25;
    _toggleButton.layer.shadowColor  = [UIColor blackColor].CGColor;
    _toggleButton.layer.shadowRadius = 6;
    _toggleButton.layer.shadowOpacity = 0.5;
    _toggleButton.layer.shadowOffset  = CGSizeMake(0, 3);
    [_toggleButton setTitle:@"☰" forState:UIControlStateNormal];
    [_toggleButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _toggleButton.titleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    [_toggleButton addTarget:self action:@selector(_toggleMenu) forControlEvents:UIControlEventTouchUpInside];

    [_overlayWindow addSubview:_toggleButton];
    _menuVisible = NO;
    [self _setMenuVisible:NO animated:NO];
}

- (void)_toggleMenu {
    [self _setMenuVisible:!_menuVisible animated:YES];
}

- (void)_setMenuVisible:(BOOL)visible animated:(BOOL)animated {
    _menuVisible = visible;
    NSString *js = visible ? @"menuPanel.style.display='block';" : @"menuPanel.style.display='none';";
    [_webView evaluateJavaScript:js completionHandler:nil];
}

- (void)showMenu { [self _setMenuVisible:YES  animated:YES]; }
- (void)hideMenu { [self _setMenuVisible:NO   animated:YES]; }

// ─── WKNavigationDelegate ────────────────────────────────────────────────────
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    // Đồng bộ trạng thái checkbox/slider từ config đã lưu
    NSString *syncJS = DL_BuildSyncJS(
        g_aimlockEnabled, g_espEnabled, g_noRecoilEnabled,
        NO, g_antibanEnabled,
        g_fovSize, 1.5f,
        g_bypassDylibHide, g_bypassStatHook, g_bypassIntegrity
    );
    [_webView evaluateJavaScript:syncJS completionHandler:nil];
}

// ─── WKScriptMessageHandler ───────────────────────────────────────────────────
- (void)userContentController:(WKUserContentController *)controller
       didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.name isEqualToString:@"cheat"]) return;
    NSDictionary *body = message.body;
    NSString *feature = body[@"feature"];
    NSString *value   = body[@"value"];
    BOOL boolVal = [value isEqualToString:@"true"];

    if ([feature isEqualToString:@"aimbot"]) {
        g_aimlockEnabled = boolVal;
        DL_SaveBool(@"FF_Aimbot", boolVal);
    } else if ([feature isEqualToString:@"esp"]) {
        g_espEnabled = boolVal;
        DL_SaveBool(@"FF_Wallhack", boolVal);
    } else if ([feature isEqualToString:@"recoil"]) {
        g_noRecoilEnabled = boolVal;
        DL_SaveBool(@"FF_NoRecoil", boolVal);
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
            NULL, &g_antibanEnabled,
            &g_fovSize, NULL,
            &g_bypassDylibHide, &g_bypassStatHook, &g_bypassIntegrity
        );
        char *tag = DL_STR(0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16);
        NSLog(@"%s Config reset to defaults.", tag);
        DL_FREE(tag);
    }
}

@end

// ─── Logos hooks ──────────────────────────────────────────────────────────────

%hook UIApplication

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    BOOL result = %orig;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [DuyLocMenuController sharedInstance];
    });
    return result;
}

%end

// ─── Logos hooks ──────────────────────────────────────────────────────────────

%hook NSData

+ (instancetype)dataWithContentsOfFile:(NSString *)path {
    if (g_bypassIntegrity && DL_ShouldBlockIntegrityPath(path)) return nil;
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

%end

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

// ─── Constructor ──────────────────────────────────────────────────────────────
%ctor {
    // Bundle ID guard — chỉ chạy trong process Free Fire
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    NSArray  *ffBundles = @[@"com.dts.freefireth", @"com.dts.freefiremax", @"com.garena.game.fflite"];
    if (![ffBundles containsObject:bundleID]) return;

    // Khởi động bypass layer ngay lập tức
    DL_BypassInit();

    // Khôi phục cấu hình đã lưu từ lần chạy trước
    DL_RestoreConfig(
        &g_aimlockEnabled, &g_espEnabled, &g_noRecoilEnabled,
        NULL, &g_antibanEnabled,
        &g_fovSize, NULL,
        &g_bypassDylibHide, &g_bypassStatHook, &g_bypassIntegrity
    );

    char *tag = DL_STR(0x10,0x0F,0x3E,0x32,0x07,0x24,0x28,0x16); // "[DuyLoc]"
    NSLog(@"%s Tweak loaded. Config restored.", tag);
    DL_FREE(tag);
    @autoreleasepool {
        [DuyLocMenuController sharedInstance];
    }
}
