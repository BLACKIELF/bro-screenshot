#import <Cocoa/Cocoa.h>
#include "geometry.inc"

// Window/screen/view protocol doubles: no NSWindow, NSApplication or capture.
@interface QAScreen : NSObject
@property NSRect frame;
@property NSRect visibleFrame;
+ (NSArray *)screens;
@end
static NSArray *testScreens;
@implementation QAScreen
+ (NSArray *)screens { return testScreens; }
@end

@interface QAWindow : NSObject
@property NSRect frame;
@property BOOL visible;
@property QAScreen *screen;
- (NSRect)convertRectToScreen:(NSRect)rect;
@end
@implementation QAWindow
- (NSRect)convertRectToScreen:(NSRect)rect {
    return NSOffsetRect(rect,self.frame.origin.x,self.frame.origin.y);
}
@end

@interface QACaptureView : NSObject
@property NSRect selectedRect;
@property QAWindow *window;
@property NSPoint offset;
@property BOOL flipped;
@property CGFloat height;
- (NSRect)convertRect:(NSRect)rect toView:(id)view;
@end
@implementation QACaptureView
- (NSRect)convertRect:(NSRect)rect toView:(id)view {
    if (self.flipped) rect.origin.y = self.height - NSMaxY(rect);
    return NSOffsetRect(rect,self.offset.x,self.offset.y);
}
@end

@interface QAController : NSObject
@property QACaptureView *captureView;
@end
@implementation QAController
@end

@interface TCPinToolbarPanel : NSObject
@property(weak) QAController *captureController;
@property NSRect frame;
@property BOOL visible;
@property NSUInteger moves;
- (void)setFrameOrigin:(NSPoint)point;
- (void)orderOut:(id)sender;
@end
@implementation TCPinToolbarPanel
- (void)setFrameOrigin:(NSPoint)p {
    self.frame = (NSRect){p,self.frame.size};
    self.moves++;
}
- (void)orderOut:(id)sender { self.visible = NO; }
@end

@interface QAWorker : NSObject
@property NSMapTable<QAWindow *,TCPinToolbarPanel *> *pinToolbarPanels;
- (BOOL)positionPinToolbar:(TCPinToolbarPanel *)panel besideWindow:(QAWindow *)toolbar;
- (void)updatePinToolbarForController:(id)controller;
- (void)toolbarFrameChanged:(NSNotification *)notification;
@end
#define NSWindow QAWindow
#define NSView QACaptureView
#define NSScreen QAScreen
@implementation QAWorker
#include "updates.inc"
@end
#undef NSWindow
#undef NSView
#undef NSScreen

static QAWorker *worker;
static void (*nativeSelectionDidChange)(id, SEL);
#include "selection-hook.inc"
static NSUInteger checks, nativeCalls;
static void Check(BOOL ok, const char *name) {
    checks++;
    if (!ok) { fprintf(stderr,"FAIL %s\n",name); exit(1); }
}
static void NativeSelectionChange(QAController *controller, SEL selector) {
    nativeCalls++;
    controller.captureView.selectedRect = NSMakeRect(0,0,1440,840);
}

int main(void) { @autoreleasepool {
    QAScreen *screen = [QAScreen new];
    screen.frame = NSMakeRect(-1440,-900,1440,900);
    screen.visibleFrame = screen.frame;
    testScreens = @[screen];
    QAWindow *owner = [QAWindow new];
    owner.frame = screen.frame; owner.screen = screen;
    QAWindow *toolbar = [QAWindow new];
    toolbar.frame = NSMakeRect(-640,-895,640,44);
    toolbar.visible = YES; toolbar.screen = screen;
    QACaptureView *capture = [QACaptureView new];
    capture.window = owner; capture.selectedRect = NSMakeRect(300,0,1140,700);
    QAController *controller = [QAController new];
    controller.captureView = capture;
    TCPinToolbarPanel *panel = [TCPinToolbarPanel new];
    panel.frame = NSMakeRect(0,0,284,30);
    panel.visible = YES; panel.captureController = controller;
    worker = [QAWorker new];
    worker.pinToolbarPanels = [NSMapTable strongToStrongObjectsMapTable];
    [worker.pinToolbarPanels setObject:panel forKey:toolbar];

    Check([worker positionPinToolbar:panel besideWindow:toolbar], "initial position");
    Check(TCPinOverlap(panel.frame,NSOffsetRect(capture.selectedRect,-1440,-900)) == 0,
          "selection converted to negative screen coordinates");
    screen.visibleFrame = NSMakeRect(-1400,-850,1360,800);
    Check([worker positionPinToolbar:panel besideWindow:toolbar],
          "position within AppKit usable display");
    Check(NSContainsRect(screen.visibleFrame,panel.frame),
          "menu bar and Dock area excluded");
    screen.visibleFrame = screen.frame;
    Check([worker positionPinToolbar:panel besideWindow:toolbar],
          "restores full display test state");
    NSUInteger moves = panel.moves;
    [worker updatePinToolbarForController:controller];
    Check(panel.moves == moves, "unchanged frame avoids move notification churn");

    nativeSelectionDidChange = (void *)NativeSelectionChange;
    SelectionDidChangeHook(controller,NSSelectorFromString(@"selectionDidChange"));
    Check(nativeCalls == 1 && panel.moves > moves,
          "native callback executes once before reposition");
    Check(TCPinOverlap(panel.frame,NSOffsetRect(capture.selectedRect,-1440,-900)) == 0,
          "changed selection reflected without native toolbar movement");

    capture.flipped = YES; capture.height = 900; capture.offset = NSMakePoint(0,5);
    capture.selectedRect = NSMakeRect(0,65,1440,840);
    Check([worker positionPinToolbar:panel besideWindow:toolbar],
          "flipped nested capture view");
    Check(TCPinOverlap(panel.frame,NSMakeRect(-1440,-900,1440,840)) == 0,
          "uses convertRect before convertRectToScreen");
    capture.flipped = NO; capture.offset = NSZeroPoint;
    capture.selectedRect = NSMakeRect(0,60,1440,840);
    for (NSNotificationName name in @[NSWindowDidMoveNotification,
                                      NSWindowDidResizeNotification,
                                      NSWindowDidChangeScreenNotification]) {
        toolbar.frame = NSMakeRect(-640,-50,640,44);
        [worker toolbarFrameChanged:
            [NSNotification notificationWithName:name object:toolbar]];
        Check(TCPinOverlap(panel.frame,NSOffsetRect(capture.selectedRect,-1440,-900)) == 0,
              "notification repositions outside selection");
    }

    // Simulate AppKit's later child-window move, then drain the queued repair.
    panel.frame = NSMakeRect(-500,-500,284,30);
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!drained && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                              beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    Check(drained &&
          TCPinOverlap(panel.frame,NSOffsetRect(capture.selectedRect,-1440,-900)) == 0,
          "deferred correction after AppKit child movement");

    moves = panel.moves; panel.visible = NO;
    SelectionDidChangeHook(controller,NSSelectorFromString(@"selectionDidChange"));
    [worker toolbarFrameChanged:
        [NSNotification notificationWithName:NSWindowDidMoveNotification object:toolbar]];
    Check(!panel.visible && panel.moves == moves,
          "hidden panel not resurrected by selection/notification");
    panel.visible = YES; toolbar.visible = NO;
    [worker updatePinToolbarForController:controller];
    Check(!panel.visible, "native toolbar hidden hides extra panel");
    toolbar.visible = YES; panel.visible = YES; capture.selectedRect = NSZeroRect;
    [worker updatePinToolbarForController:controller];
    Check(!panel.visible, "empty selection hides extra panel");
    panel.visible = YES; capture.window = nil;
    [worker updatePinToolbarForController:controller];
    Check(!panel.visible, "detached capture view hides extra panel");
    printf("PASS update integration: %lu assertions; production methods/hooks "
           "with window/view/screen doubles, no GUI\n", (unsigned long)checks);
    return 0;
} }
