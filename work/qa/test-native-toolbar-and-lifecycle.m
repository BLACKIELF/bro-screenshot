#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "../TCLifecycleAgent.h"
#include <assert.h>

// Extract and test the actual production TCNativeToolbarOrigin and
// FindToolbarPositionHook coordinate conversion without launching GUI.
static CGFloat TestOverlap(NSRect a, NSRect b) {
    NSRect i = NSIntersectionRect(a, b);
    return i.size.width * i.size.height;
}

#define TCPinOverlap TestOverlap
#include "native-toolbar-geometry.inc"
#undef TCPinOverlap

// Window/screen/view doubles to test FindToolbarPositionHook on offset displays.
@interface NTQAScreen : NSObject
@property NSRect frame;
@property NSRect visibleFrame;
+ (NSArray *)screens;
+ (NTQAScreen *)mainScreen;
@end
static NSArray *ntScreens;
@implementation NTQAScreen
+ (NSArray *)screens { return ntScreens; }
+ (NTQAScreen *)mainScreen { return ntScreens.firstObject; }
@end

@interface NTQAWindow : NSObject
@property NSRect frame;
@property NTQAScreen *screen;
- (NSRect)convertRectToScreen:(NSRect)rect;
@end
@implementation NTQAWindow
- (NSRect)convertRectToScreen:(NSRect)rect {
    return NSOffsetRect(rect, self.frame.origin.x, self.frame.origin.y);
}
@end

@interface NTQAView : NSObject
@property NSRect selectedRect;
@property NTQAWindow *window;
- (NSRect)convertRect:(NSRect)rect toView:(id)view;
@end
@implementation NTQAView
- (NSRect)convertRect:(NSRect)rect toView:(id)view { return rect; }
@end

@interface NTQAToolbarController : NSObject
@property(strong) NTQAWindow *window;
@end
@implementation NTQAToolbarController
@end

@interface NTQAController : NSObject
@property NTQAView *captureView;
@property NTQAToolbarController *toolbarWindowController;
@property NTQAView *view;
@end
@implementation NTQAController
@end

static NSPoint (*nativeFindToolbarPosition)(id, SEL);
static NSPoint FallbackNativePos(id receiver, SEL sel) {
    return NSMakePoint(-99999, -99999);
}

#define NSWindowController NTQAToolbarController
#define NSViewController NTQAController
#define NSWindow NTQAWindow
#define NSView NTQAView
#define NSScreen NTQAScreen
#define TCPinOverlap TestOverlap
#include "find-toolbar-hook.inc"
#undef NSWindowController
#undef NSViewController
#undef NSWindow
#undef NSView
#undef NSScreen
#undef TCPinOverlap

static void Check(BOOL ok, const char *label) {
    if (!ok) { fprintf(stderr, "FAIL %s\n", label); exit(1); }
}

int main(void) {
    @autoreleasepool {
        NSSize tb = NSMakeSize(600, 44);
        NSRect full = NSMakeRect(0, 0, 1440, 900);
        NSRect vis = NSMakeRect(0, 64, 1440, 811); // 64pt Dock bottom, 25pt menubar top

        // 1. Bottom-of-screen capture (y=0): must move ABOVE selection, zero overlap.
        NSRect bottomSel = NSMakeRect(300, 0, 640, 300);
        NSPoint p = TCNativeToolbarOrigin(bottomSel, tb, &vis, &full, 1);
        NSRect r = (NSRect){p, tb};
        Check(NSContainsRect(vis, r), "bottom capture stays in visibleFrame");
        Check(TestOverlap(r, bottomSel) == 0, "bottom capture toolbar does not overlap selection");
        Check(NSMinY(r) >= NSMaxY(bottomSel), "bottom capture moves above selection");

        // 2. Right above Dock (y=65): native bug puts toolbar under Dock at y=11; we move ABOVE.
        NSRect dockAdj = NSMakeRect(300, 65, 640, 300);
        p = TCNativeToolbarOrigin(dockAdj, tb, &vis, &full, 1);
        r = (NSRect){p, tb};
        Check(NSContainsRect(vis, r), "dock-adjacent stays above Dock");
        Check(TestOverlap(r, dockAdj) == 0, "dock-adjacent zero overlap");
        Check(NSMinY(r) >= NSMaxY(dockAdj), "dock-adjacent flips above selection");

        // 3. Normal middle/top capture: prefers BELOW selection (WeChat standard).
        NSRect midSel = NSMakeRect(300, 300, 640, 400);
        p = TCNativeToolbarOrigin(midSel, tb, &vis, &full, 1);
        r = (NSRect){p, tb};
        Check(NSContainsRect(vis, r) && TestOverlap(r, midSel) == 0, "middle capture valid");
        Check(NSMaxY(r) <= NSMinY(midSel), "middle capture prefers below selection");

        // 4. Exact 44pt strip above selection (gap=0) avoids falling back inside selection.
        NSRect tightSel = NSMakeRect(0, 0, 1440, 856);
        p = TCNativeToolbarOrigin(tightSel, tb, &vis, &full, 1);
        r = (NSRect){p, tb};
        Check(NSContainsRect(full, r) && TestOverlap(r, tightSel) == 0, "exact 44pt strip clears selection");

        // 5. Tall selection on left: uses free right side with zero overlap.
        NSRect tallLeft = NSMakeRect(0, 0, 700, 900);
        p = TCNativeToolbarOrigin(tallLeft, tb, &vis, &full, 1);
        r = (NSRect){p, tb};
        Check(NSContainsRect(vis, r) && TestOverlap(r, tallLeft) == 0, "tall left uses free right side");

        // 6. Multi-display 100% full-screen capture on screen 0: moves to screen 1 with ZERO overlap!
        NSRect vis2[2] = {vis, NSMakeRect(1440, 64, 1920, 991)};
        NSRect full2[2] = {full, NSMakeRect(1440, 0, 1920, 1080)};
        p = TCNativeToolbarOrigin(full, tb, vis2, full2, 2);
        r = (NSRect){p, tb};
        Check(NSContainsRect(vis2[1], r) && TestOverlap(r, full) == 0, "multi-display fullscreen moves to adjacent monitor with zero overlap");

        // 7. Single-display 100% full-screen capture: documented fallback inside visibleFrame above Dock.
        p = TCNativeToolbarOrigin(full, tb, &vis, &full, 1);
        r = (NSRect){p, tb};
        Check(NSContainsRect(vis, r), "single-display fullscreen fallback stays inside visibleFrame above Dock");

        // 8. CRITICAL: Secondary negative-origin monitor via actual FindToolbarPositionHook!
        // Catches any view-coordinate vs global-screen-coordinate regression.
        NTQAScreen *sec = [NTQAScreen new];
        sec.frame = NSMakeRect(-1920, -200, 1920, 1080);
        sec.visibleFrame = NSMakeRect(-1920, -136, 1920, 991);
        ntScreens = @[sec];
        NTQAWindow *owner = [NTQAWindow new];
        owner.frame = sec.frame;
        owner.screen = sec;
        NTQAWindow *tbWin = [NTQAWindow new];
        tbWin.frame = NSMakeRect(0, 0, 600, 44);
        NTQAToolbarController *tbCtrl = [NTQAToolbarController new];
        tbCtrl.window = tbWin;
        NTQAView *capView = [NTQAView new];
        capView.window = owner;
        // View-local bottom capture on secondary monitor: (300, 0, 640, 300)
        // Global screen coords: (-1620, -200, 640, 300)
        capView.selectedRect = NSMakeRect(300, 0, 640, 300);
        NTQAController *ctrl = [NTQAController new];
        ctrl.captureView = capView;
        ctrl.view = capView;
        ctrl.toolbarWindowController = tbCtrl;
        nativeFindToolbarPosition = FallbackNativePos;

        NSPoint hooked = FindToolbarPositionHook(ctrl, @selector(description));
        NSRect hookedRect = (NSRect){hooked, tb};
        NSRect expectedSelScreen = NSMakeRect(-1620, -200, 640, 300);
        Check(hooked.x < 0, "hook returns negative global screen X on left secondary monitor (NOT view-local X)");
        Check(NSContainsRect(sec.visibleFrame, hookedRect), "hook result contained in secondary screen visibleFrame");
        Check(TestOverlap(hookedRect, expectedSelScreen) == 0, "hook result clears selection in global screen coords");
        Check(NSMinY(hookedRect) >= NSMaxY(expectedSelScreen), "hook moves toolbar above bottom capture on secondary screen");

        // 9. Lifecycle policy & WeChat / WeChat2 bundle ID detection.
        Check(TCIsWeChatBundleIdentifier("com.tencent.xinWeChat"), "matches official WeChat");
        Check(TCIsWeChatBundleIdentifier("com.tencent.xinWeChat2"), "matches WeChat2");
        Check(TCIsWeChatBundleIdentifier("com.tencent.xinWeChat12"), "matches WeChat12");
        Check(!TCIsWeChatBundleIdentifier(NULL), "rejects NULL");
        Check(!TCIsWeChatBundleIdentifier(""), "rejects empty");
        Check(!TCIsWeChatBundleIdentifier("com.tencent.xinWeChat.helper"), "rejects helper");
        Check(!TCIsWeChatBundleIdentifier("com.tencent.xinWeChatAppEx"), "rejects AppEx");
        Check(!TCIsWeChatBundleIdentifier("com.tencent.xinWeChat2a"), "rejects non-digit suffix");
        Check(!TCIsWeChatBundleIdentifier("com.tencent.wechatwebdevtools"), "rejects devtools");
        Check(!TCIsWeChatBundleIdentifier("com.tencent.qq"), "rejects QQ");

        // All 8 decision table combinations of TCLifecycleDecide.
        Check(TCLifecycleDecide(true,  true,  false) == TCLifecycleDecisionTerminate, "wechat+tool -> terminate");
        Check(TCLifecycleDecide(true,  true,  true)  == TCLifecycleDecisionTerminate, "wechat+tool+inflight -> terminate");
        Check(TCLifecycleDecide(true,  false, false) == TCLifecycleDecisionNone, "wechat only -> none");
        Check(TCLifecycleDecide(true,  false, true)  == TCLifecycleDecisionNone, "wechat+inflight -> none");
        Check(TCLifecycleDecide(false, false, false) == TCLifecycleDecisionLaunch, "none running -> launch");
        Check(TCLifecycleDecide(false, false, true)  == TCLifecycleDecisionNone, "launch inflight -> none");
        Check(TCLifecycleDecide(false, true,  false) == TCLifecycleDecisionNone, "tool running -> none");
        Check(TCLifecycleDecide(false, true,  true)  == TCLifecycleDecisionNone, "tool+inflight -> none");

        puts("PASS native toolbar global-screen placement (primary, Dock-adjacent, bottom-flip, multi-display, negative-origin hook) and WeChat/WeChat2 lifecycle policy.");
        return 0;
    }
}
