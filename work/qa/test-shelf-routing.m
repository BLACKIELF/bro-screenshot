#define main TCApplicationMain
#import "../main.m"
#undef main
#import <objc/runtime.h>
#include <assert.h>

// Execute the real parent event routing and rememberScreenshot implementation.
// All UI/external services are replaced; private result boards remain real.
BOOL TCVerifyEngine(NSError **error) { abort(); }
int TCRunCaptureWorker(void) { abort(); }
TCSession *TCSessionCreate(const char *exe, const char *mode, void (*event)(const char *, int, void *), void *ctx) { abort(); }
int TCSessionStart(TCSession *session) { abort(); }
void TCSessionCancel(TCSession *session) { abort(); }
int TCSessionIsActive(TCSession *session) { return 0; }
void TCSessionDestroy(TCSession *session) { abort(); }
int TCSessionRunFakeWorker(const char *mode) { abort(); }
int TCLifecycleAgentMain(void) { abort(); }
BOOL TCLifecycleAgentEnabled(void) { abort(); }
BOOL TCLifecycleAgentRegistered(void) { abort(); }
BOOL TCLifecycleAgentCanRegister(void) { abort(); }
NSString *TCLifecycleAgentStatus(void) { abort(); }
BOOL TCSetLifecycleAgentEnabled(BOOL enabled, NSError **error) { abort(); }
BOOL TCLifecycleAppIsInstalled(void) { abort(); }
NSString *TCRecognizeImageText(NSData *png, NSError **error) { abort(); }
void TCShowTextResult(const char *text, const char *title) { abort(); }
void TCShowImageTranslation(const void *image, const void *regions, const void *owner,
    double x, double y, double width, double height, TCImageTranslationCompletion completion) { abort(); }
void TCDismissImageTranslation(void) { }

@interface TCScreenshotShelf ()
@property NSMutableArray<NSData *> *received;
@property BOOL failAdd;
@property BOOL busy;
@end
@implementation TCScreenshotShelf
- (instancetype)init { if ((self = [super init])) self.received = [NSMutableArray new]; return self; }
- (instancetype)initWithDirectoryURL:(NSURL *)directory monitor:(BOOL)monitor { return [self init]; }
- (BOOL)addPNG:(NSData *)png error:(NSError **)error {
    if (self.failAdd) {
        if (error) *error = [NSError errorWithDomain:@"SyntheticShelf" code:1 userInfo:@{NSLocalizedDescriptionKey:@"test storage failure"}];
        return NO;
    }
    [self.received addObject:png]; return YES;
}
- (NSData *)latestPNG { return self.received.lastObject; }
- (NSInteger)count { return (NSInteger)self.received.count; }
- (NSArray<NSURL *> *)URLs { return @[]; }
- (BOOL)interactionBusy { return self.busy; }
- (void)toggle { abort(); }
- (void)invalidate { }
@end

@interface TCRouteMenuItem : NSObject
@property(getter=isEnabled) BOOL enabled;
@property NSString *title;
@end
@implementation TCRouteMenuItem
@end
@interface TCRouteWorkspace : NSObject
@property NSRunningApplication *frontmostApplication;
@end
@implementation TCRouteWorkspace
@end
@interface TCRouteApp : CaptureApp
@property NSString *lastStatus;
@property NSUInteger pinCalls;
@property NSUInteger messageCalls;
@end
@implementation TCRouteApp
- (void)setStatus:(NSString *)message { self.lastStatus = message; }
- (void)pinLastScreenshot:(id)sender { self.pinCalls++; }
- (void)showMessage:(NSString *)message detail:(NSString *)detail { self.messageCalls++; }
- (void)showRecognizedText:(id)sender { abort(); }
- (void)showRedactionPreview:(NSData *)png count:(NSUInteger)count { abort(); }
@end

static NSPasteboard *unrelatedBoard;
static NSUInteger generalReads;
static TCRouteWorkspace *workspace;
static id TestGeneral(id receiver, SEL selector) { generalReads++; return unrelatedBoard; }
static id TestWorkspace(id receiver, SEL selector) { return workspace; }
static NSData *MakePNG(BOOL red) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:1 pixelsHigh:1 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:4 bitsPerPixel:32];
    const uint8_t pixel[] = {red ? 255 : 0, 0, red ? 0 : 255, 255};
    memcpy(rep.bitmapData, pixel, sizeof(pixel));
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}
static TCRouteApp *NewApp(NSData *old) {
    TCRouteApp *app = [TCRouteApp new];
    app.screenshotShelf = [TCScreenshotShelf new];
    app.captureItem = (id)[TCRouteMenuItem new];
    app.pinScreenshotItem = (id)[TCRouteMenuItem new];
    app.lastScreenshotPNG = old;
    app.registrationOK = YES;
    app.sessionPending = YES;
    app.screenshotShelf.captureActive = YES;
    [app receivedSessionEvent:@"spawn" value:getpid()];
    return app;
}
static void AssertReleased(void) {
    NSPasteboard *board = [NSPasteboard pasteboardWithName:
        [NSString stringWithFormat:@"local.yichen.TencentCapture.result-%d", getpid()]];
    assert(board.pasteboardItems.count == 0);
    [board releaseGlobally];
}
int main(void) {
    @autoreleasepool {
        Method general = class_getClassMethod(NSPasteboard.class, @selector(generalPasteboard));
        IMP oldGeneral = method_setImplementation(general, (IMP)TestGeneral);
        Method sharedWorkspace = class_getClassMethod(NSWorkspace.class, @selector(sharedWorkspace));
        IMP oldWorkspace = method_setImplementation(sharedWorkspace, (IMP)TestWorkspace);
        workspace = [TCRouteWorkspace new];
        unrelatedBoard = [NSPasteboard pasteboardWithName:
            [NSString stringWithFormat:@"local.yichen.TencentCapture.qa-unrelated-%d", getpid()]];
        NSData *completed = MakePNG(YES), *unrelated = MakePNG(NO);
        assert(![completed isEqualToData:unrelated]);
        [unrelatedBoard clearContents];
        assert([unrelatedBoard setData:unrelated forType:@"local.yichen.TencentCapture.captured-png"]);
        assert([unrelatedBoard setData:unrelated forType:NSPasteboardTypePNG]);

        for (NSNumber *code in @[@0, @1, @31]) {
            assert(TCPublishCaptureResult(completed, code.intValue));
            TCRouteApp *app = NewApp(unrelated);
            [app receivedSessionEvent:@"exit" value:code.intValue];
            assert([app.lastScreenshotPNG isEqualToData:completed]);
            assert(app.pinScreenshotItem.enabled && app.screenshotShelf.count == 1);
            assert([app.screenshotShelf.latestPNG isEqualToData:completed]);
            assert(app.pinCalls == (code.intValue == 31 ? 1 : 0));
            assert(!app.sessionPending && !app.screenshotShelf.captureActive && app.activeWorkerPID == 0);
            [app receivedSessionEvent:@"exit" value:code.intValue];
            assert(app.screenshotShelf.count == 1 && app.pinCalls == (code.intValue == 31 ? 1 : 0));
            assert(generalReads == 0);
            AssertReleased();
            printf("PASS parent_success exit=%d exact_private_pixels=1 latest_updated=1 stored_once=1 pin_calls=%lu general_reads=0\n",
                code.intValue, (unsigned long)app.pinCalls);
        }
        for (NSNumber *code in @[@10, @11, @20, @24, @28, @137]) {
            assert(TCPublishCaptureResult(completed, 0)); // Simulate a stale/partial result.
            TCRouteApp *app = NewApp(unrelated);
            [app receivedSessionEvent:@"exit" value:code.intValue];
            assert([app.lastScreenshotPNG isEqualToData:unrelated]);
            assert(app.screenshotShelf.count == 0 && app.pinCalls == 0 && generalReads == 0);
            AssertReleased();
            printf("PASS parent_nonimage exit=%d no_store=1 old_latest_preserved=1 cleanup=1\n", code.intValue);
        }
        for (NSNumber *code in @[@0, @1, @31]) {
            TCDiscardCaptureResult(getpid());
            TCRouteApp *app = NewApp(unrelated);
            [app receivedSessionEvent:@"exit" value:code.intValue];
            assert(app.screenshotShelf.count == 0 && app.pinCalls == 0 && generalReads == 0);
            assert([app.lastScreenshotPNG isEqualToData:unrelated]);
            assert([app.lastStatus containsString:@"未能读取"]);
            printf("PASS parent_missing exit=%d no_general_fallback=1 no_stale_pin=1 status_reported=1\n", code.intValue);
        }
        assert(TCPublishCaptureResult(completed, 0));
        TCRouteApp *wrongCode = NewApp(unrelated);
        [wrongCode receivedSessionEvent:@"exit" value:1];
        assert(wrongCode.screenshotShelf.count == 0 && [wrongCode.lastScreenshotPNG isEqualToData:unrelated]);
        AssertReleased();
        puts("PASS parent_metadata_exit_mismatch no_store=1 cleanup=1");

        assert(TCPublishCaptureResult(completed, 1));
        TCRouteApp *storageFailure = NewApp(unrelated);
        storageFailure.screenshotShelf.failAdd = YES;
        [storageFailure receivedSessionEvent:@"exit" value:1];
        assert([storageFailure.lastScreenshotPNG isEqualToData:completed]);
        assert(storageFailure.pinScreenshotItem.enabled && storageFailure.screenshotShelf.count == 0);
        assert([storageFailure.lastStatus containsString:@"收纳未完成"]);
        puts("PASS parent_store_failure latest_still_available=1 storage_error_reported=1");

        TCRouteApp *guarded = NewApp(unrelated);
        guarded.sessionPending = NO;
        guarded->_session = (TCSession *)(uintptr_t)1;
        activeImageSavePanel = (id)[NSObject new];
        [guarded capture:nil]; // TCSessionStart and permission/UI paths abort in this harness.
        assert(!guarded.sessionPending && [guarded.lastStatus containsString:@"保存"]);
        activeImageSavePanel = nil;
        guarded.screenshotShelf.busy = YES;
        [guarded capture:nil];
        assert(!guarded.sessionPending && [guarded.lastStatus containsString:@"标注"]);
        guarded->_session = NULL;
        puts("PASS parent_capture_gate save_panel_and_shelf_interaction_no_worker=1");

        assert(generalReads == 0 && !NSApp);
        [unrelatedBoard releaseGlobally];
        method_setImplementation(sharedWorkspace, oldWorkspace);
        method_setImplementation(general, oldGeneral);
        puts("PASS shelf_routing complete real_general_pasteboard_access=0 windows=0");
        return 0;
    }
}
