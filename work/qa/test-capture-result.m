#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "../TCWorker.m"
#include <assert.h>
#include <arpa/inet.h>
#include <zlib.h>

// No UI, screen recording or real general pasteboard access. The production
// worker is exercised with only its save panel, general-board accessor and
// process exit substituted. Result boards and disk writes remain real.
static NSUInteger finishCalls;
static int finishCode;
static NSUInteger generalAccessorCalls;
static NSUInteger resultWriteCalls;
static int failResultWrite;
static BOOL failCopyWrite;
static NSPasteboard *copyBoard;
static NSData *samplePNG;
static NSImage *sampleImage;

@interface TCResultOversizedData : NSData
@end
@implementation TCResultOversizedData
- (NSUInteger)length { return 256 * 1024 * 1024 + 1; }
- (const void *)bytes { abort(); } // Length limit must run before data access.
@end

void TCWorkerFinish(int exitCode) { finishCalls++; finishCode = exitCode; }
void TCWorkerPulse(char state) { }
int TCWorkerGuardStart(void) { abort(); }
NSString *TCRecognizeImageText(NSData *data, NSError **error) { abort(); }
NSArray<NSString *> *TCRecognizeImageCodes(NSData *data, NSError **error) { abort(); }
NSData *TCRedactImage(NSData *data, NSUInteger *count, NSError **error) { abort(); }
NSArray<NSDictionary *> *TCImageTextRegions(NSData *data, NSError **error) { abort(); }
NSArray<NSDictionary *> *TCImageMosaicRegions(NSData *data, NSError **error) { abort(); }
NSData *TCPixelateImageRegions(NSData *data, NSArray<NSDictionary *> *regions, NSError **error) { abort(); }
void TCShowImageTranslation(const void *image, const void *regions, const void *owner,
    double x, double y, double width, double height, TCImageTranslationCompletion completion) { abort(); }
void TCDismissImageTranslation(void) { }

@interface TCResultTestSavePanel : NSObject
@property NSArray *allowedContentTypes;
@property NSString *nameFieldStringValue;
@property NSURL *URL;
@property NSModalResponse response;
- (void)beginWithCompletionHandler:(void (^)(NSModalResponse))completion;
@end
@implementation TCResultTestSavePanel
- (void)beginWithCompletionHandler:(void (^)(NSModalResponse))completion { completion(self.response); }
@end
static TCResultTestSavePanel *savePanel;
static id TestSavePanel(id receiver, SEL selector) { return savePanel; }
static id TestGeneralPasteboard(id receiver, SEL selector) {
    generalAccessorCalls++;
    return copyBoard;
}
static BOOL (*nativeWriteObjects)(id, SEL, NSArray *);
static BOOL TestWriteObjects(NSPasteboard *board, SEL selector, NSArray *objects) {
    if ([board.name hasPrefix:@"local.yichen.TencentCapture.result-"]) {
        resultWriteCalls++;
        if (failResultWrite == 2) [NSException raise:@"SyntheticPasteboardFailure" format:@"test"];
        if (failResultWrite) return NO;
    }
    if (board == copyBoard && failCopyWrite) return NO;
    return nativeWriteObjects(board, selector, objects);
}

@interface JTCaptureViewController : NSObject
- (NSImage *)generateCapturedImage;
@end
@implementation JTCaptureViewController
- (NSImage *)generateCapturedImage { return sampleImage; }
@end
@interface TCResultTestPinSender : NSObject
@property id captureController;
@end
@implementation TCResultTestPinSender
@end

static NSString *BoardName(pid_t pid) {
    return [NSString stringWithFormat:@"local.yichen.TencentCapture.result-%d", pid];
}
static NSData *MakePNG(void) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:3 pixelsHigh:2 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:12 bitsPerPixel:32];
    const uint8_t pixels[] = {255,0,0,255, 0,255,0,255, 0,0,255,255,
                              255,255,0,255, 0,255,255,255, 255,0,255,255};
    memcpy(rep.bitmapData, pixels, sizeof(pixels));
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}
static void AppendPNGChunk(NSMutableData *data, const char *type, NSData *contents) {
    uint32_t length = htonl((uint32_t)contents.length);
    [data appendBytes:&length length:4];
    [data appendBytes:type length:4];
    [data appendData:contents];
    uLong checksum = crc32(0, (const Bytef *)type, 4);
    checksum = crc32(checksum, contents.bytes, (uInt)contents.length);
    uint32_t bigCRC = htonl((uint32_t)checksum);
    [data appendBytes:&bigCRC length:4];
}
static NSData *PNGWithDeclaredSize(uint32_t width, uint32_t height) {
    // A real 1-bit grayscale PNG needs only ~8 MiB of fixture raw pixels.
    // ImageIO can read its dimensions; production must reject before decoding.
    const uint8_t signature[] = {137,80,78,71,13,10,26,10};
    NSMutableData *data = [NSMutableData dataWithBytes:signature length:8];
    uint8_t header[13] = {0};
    uint32_t bigWidth = htonl(width), bigHeight = htonl(height);
    memcpy(header, &bigWidth, 4); memcpy(header + 4, &bigHeight, 4);
    header[8] = 1;
    AppendPNGChunk(data, "IHDR", [NSData dataWithBytes:header length:13]);
    NSMutableData *raw = [NSMutableData dataWithLength:((width + 7) / 8 + 1) * height];
    uLongf size = compressBound((uLong)raw.length);
    NSMutableData *compressed = [NSMutableData dataWithLength:size];
    assert(compress2(compressed.mutableBytes, &size, raw.bytes, (uLong)raw.length, 1) == Z_OK);
    compressed.length = size;
    AppendPNGChunk(data, "IDAT", compressed);
    AppendPNGChunk(data, "IEND", [NSData data]);
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    assert(source);
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    CFRelease(source);
    assert([properties[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedLongLongValue] == width);
    assert([properties[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedLongLongValue] == height);
    return data;
}
static void AssertEmpty(pid_t pid) {
    NSPasteboard *board = [NSPasteboard pasteboardWithName:BoardName(pid)];
    assert(board.pasteboardItems.count == 0);
    [board releaseGlobally];
}
static int Child(NSString *mode, int publishCode, int exitCode) {
    TCDiscardCaptureResult(getpid());
    if ([mode isEqualToString:@"normal"]) {
        assert(TCPublishCaptureResult(samplePNG, publishCode));
    } else {
        NSPasteboard *board = [NSPasteboard pasteboardWithName:BoardName(getpid())];
        NSPasteboardItem *item = [NSPasteboardItem new];
        NSData *data = [mode isEqualToString:@"invalid"] ? [@"not a PNG" dataUsingEncoding:NSUTF8StringEncoding] : samplePNG;
        assert([item setData:data forType:NSPasteboardTypePNG]);
        if (![mode isEqualToString:@"missing-meta"])
            assert([item setString:@(publishCode).stringValue forType:@"local.yichen.TencentCapture.result-exit"]);
        [board clearContents];
        if ([mode isEqualToString:@"multiple"]) {
            NSPasteboardItem *second = [NSPasteboardItem new];
            assert([second setData:samplePNG forType:NSPasteboardTypePNG]);
            assert(([board writeObjects:@[item, second]]));
        } else assert([board writeObjects:@[item]]);
    }
    return exitCode;
}
static void CrossProcess(NSString *executable, NSString *mode, int published, int exited, BOOL expected) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:executable];
    task.arguments = @[@"--child", mode, @(published).stringValue, @(exited).stringValue];
    NSError *error = nil;
    assert([task launchAndReturnError:&error]);
    pid_t pid = task.processIdentifier;
    assert(pid > 0 && pid != getpid());
    [task waitUntilExit];
    assert(task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == exited);
    NSData *received = TCConsumeCaptureResult(pid, task.terminationStatus);
    if (expected) assert([received isEqualToData:samplePNG]);
    else assert(received == nil);
    assert(TCConsumeCaptureResult(pid, exited) == nil);
    AssertEmpty(pid);
    printf("PASS cross_process mode=%s published=%d exit=%d image=%d consume_once=1 cleanup=1\n",
        mode.UTF8String, published, exited, expected);
}
static void ResetWorker(void) {
    TCDiscardCaptureResult(getpid());
    worker = [TCWorker new];
    finishCalls = 0; finishCode = -1; generalAccessorCalls = 0; resultWriteCalls = 0;
    failResultWrite = 0; failCopyWrite = NO;
    [copyBoard clearContents];
}
static void WaitForFinish(void) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!finishCalls && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    assert(finishCalls == 1);
}
static void AssertImageResult(int code) {
    NSData *received = TCConsumeCaptureResult(getpid(), code);
    assert(received.length);
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:received];
    assert(rep.pixelsWide == 3 && rep.pixelsHigh == 2);
    assert(TCConsumeCaptureResult(getpid(), code) == nil);
}
static void TestWorkerActions(NSString *qaDirectory) {
    Method general = class_getClassMethod(NSPasteboard.class, @selector(generalPasteboard));
    IMP oldGeneral = method_setImplementation(general, (IMP)TestGeneralPasteboard);
    Method panel = class_getClassMethod(NSSavePanel.class, @selector(savePanel));
    IMP oldPanel = method_setImplementation(panel, (IMP)TestSavePanel);
    Method writes = class_getInstanceMethod(NSPasteboard.class, @selector(writeObjects:));
    nativeWriteObjects = (void *)method_setImplementation(writes, (IMP)TestWriteObjects);
    copyBoard = [NSPasteboard pasteboardWithName:[NSString stringWithFormat:@"local.yichen.TencentCapture.qa-copy-%d", getpid()]];
    sampleImage = [[NSImage alloc] initWithData:samplePNG];
    savePanel = [TCResultTestSavePanel new];

    ResetWorker();
    [worker finish:sampleImage save:NO];
    [worker finish:sampleImage save:NO]; // A late native callback must not export twice.
    WaitForFinish();
    assert(finishCode == TC_WORKER_EXIT_SUCCESS && resultWriteCalls == 1 && generalAccessorCalls == 1);
    assert([copyBoard dataForType:@"local.yichen.TencentCapture.captured-png"].length);
    assert([copyBoard dataForType:NSPasteboardTypeTIFF].length);
    AssertImageResult(finishCode);
    puts("PASS worker_copy image=1 tagged_compatibility=1 duplicate_finish_suppressed=1 general_board=substitute");

    ResetWorker(); failResultWrite = 1;
    [worker finish:sampleImage save:NO]; WaitForFinish();
    assert(finishCode == TC_WORKER_EXIT_SUCCESS && resultWriteCalls == 1);
    assert([copyBoard dataForType:NSPasteboardTypePNG].length);
    assert(TCConsumeCaptureResult(getpid(), finishCode) == nil);
    puts("PASS worker_copy publish_failure_preserves_copy_success=1");

    ResetWorker(); failCopyWrite = YES;
    [worker finish:sampleImage save:NO]; WaitForFinish();
    assert(finishCode == TC_WORKER_EXIT_ENCODING_FAILURE && resultWriteCalls == 0);
    AssertEmpty(getpid());
    puts("PASS worker_copy primary_failure_no_publish=1");

    for (int failure = 0; failure <= 2; failure++) {
        ResetWorker(); failResultWrite = failure;
        savePanel.response = NSModalResponseOK;
        savePanel.URL = [NSURL fileURLWithPath:[qaDirectory stringByAppendingPathComponent:
            [NSString stringWithFormat:@"capture-result-save-%d.png", failure]]];
        [worker savePNG:samplePNG]; WaitForFinish();
        assert(finishCode == TC_WORKER_EXIT_SAVE_SUCCESS && resultWriteCalls == 1 && generalAccessorCalls == 0);
        assert([[NSData dataWithContentsOfURL:savePanel.URL] isEqualToData:samplePNG]);
        if (!failure) AssertImageResult(finishCode);
        else assert(TCConsumeCaptureResult(getpid(), finishCode) == nil);
        printf("PASS worker_save channel_failure=%d file_exact=1 save_success=1 general_access=0\n", failure);
    }

    ResetWorker(); savePanel.response = NSModalResponseCancel;
    [worker savePNG:samplePNG]; WaitForFinish();
    assert(finishCode == TC_WORKER_EXIT_SAVE_CANCELLED && resultWriteCalls == 0 && generalAccessorCalls == 0);
    AssertEmpty(getpid());
    puts("PASS worker_save cancelled_no_publish=1");

    ResetWorker(); savePanel.response = NSModalResponseOK;
    savePanel.URL = [NSURL fileURLWithPath:[qaDirectory stringByAppendingPathComponent:@"missing-parent/file.png"]];
    [worker savePNG:samplePNG]; WaitForFinish();
    assert(finishCode == TC_WORKER_EXIT_SAVE_FAILURE && resultWriteCalls == 0 && generalAccessorCalls == 0);
    AssertEmpty(getpid());
    puts("PASS worker_save disk_failure_no_publish=1");

    for (int failure = 0; failure <= 1; failure++) {
        ResetWorker(); failResultWrite = failure;
        TCResultTestPinSender *sender = [TCResultTestPinSender new];
        sender.captureController = [JTCaptureViewController new];
        [worker pinSelection:(id)sender];
        [worker pinSelection:(id)sender];
        WaitForFinish();
        assert(resultWriteCalls == 1 && generalAccessorCalls == 0);
        assert(finishCode == (failure ? TC_WORKER_EXIT_ENCODING_FAILURE : TC_WORKER_EXIT_PIN_SUCCESS));
        if (!failure) AssertImageResult(finishCode);
        else AssertEmpty(getpid());
        printf("PASS worker_pin channel_failure=%d exit=%d duplicate_suppressed=1 general_access=0\n", failure, finishCode);
    }
    [copyBoard releaseGlobally];
    method_setImplementation(writes, (IMP)nativeWriteObjects);
    method_setImplementation(panel, oldPanel);
    method_setImplementation(general, oldGeneral);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        samplePNG = MakePNG(); assert(samplePNG.length);
        if (argc == 5 && !strcmp(argv[1], "--child"))
            return Child(@(argv[2]), atoi(argv[3]), atoi(argv[4]));
        assert(argc == 2);
        for (int code = 0; code < 256; code++)
            assert(TCCaptureExitHasImage(code) == (code == 0 || code == 1 || code == 31));
        assert(!TCCaptureExitHasImage(-1));
        assert(TCConsumeCaptureResult(0, 0) == nil && TCConsumeCaptureResult(-1, 0) == nil);
        TCDiscardCaptureResult(0); TCDiscardCaptureResult(-1);
        for (NSNumber *code in @[@0, @1, @31]) CrossProcess(@(argv[0]), @"normal", code.intValue, code.intValue, YES);
        CrossProcess(@(argv[0]), @"normal", 0, 1, NO);
        CrossProcess(@(argv[0]), @"normal", 0, TC_WORKER_EXIT_SAVE_FAILURE, NO);
        CrossProcess(@(argv[0]), @"invalid", 0, 0, NO);
        CrossProcess(@(argv[0]), @"missing-meta", 0, 0, NO);
        CrossProcess(@(argv[0]), @"multiple", 0, 0, NO);

        assert(TCPublishCaptureResult(samplePNG, 0));
        assert(!TCPublishCaptureResult(samplePNG, TC_WORKER_EXIT_CANCELLED));
        AssertEmpty(getpid());
        assert(!TCPublishCaptureResult(nil, 0));
        assert(!TCPublishCaptureResult([samplePNG subdataWithRange:NSMakeRange(0, 16)], 0));
        assert(!TCPublishCaptureResult([TCResultOversizedData new], 0));
        assert(!TCPublishCaptureResult(PNGWithDeclaredSize(8192, 8193), 0));
        assert(!TCPublishCaptureResult(PNGWithDeclaredSize(8193, 8192), 0));
        NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:samplePNG];
        assert(!TCPublishCaptureResult([rep representationUsingType:NSBitmapImageFileTypeTIFF properties:@{}], 0));
        assert(TCPublishCaptureResult(samplePNG, 0));
        TCDiscardCaptureResult(getpid());
        AssertEmpty(getpid());
        puts("PASS validation allowed_codes=3 invalid_pid=1 non_png_rejected=1 stale_cleared=1 explicit_cleanup=1");
        puts("PASS resource_limits bytes_over_256MiB_rejected_before_access=1 declared_pixels_over_64Mi_rejected=1");

        TestWorkerActions(@(argv[1]));
        assert(!NSApp);
        puts("PASS capture_result complete real_general_pasteboard_reads=0 real_general_pasteboard_writes=0 windows=0");
        return 0;
    }
}
