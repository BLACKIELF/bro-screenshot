#import "TCCaptureResult.h"
#import "TCSession.h"
#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#include <unistd.h>

static NSPasteboardType const TCResultExitType = @"local.yichen.TencentCapture.result-exit";

static NSPasteboard *TCResultBoard(pid_t workerPID) {
    if (workerPID <= 0) return nil;
    return [NSPasteboard pasteboardWithName:
        [NSString stringWithFormat:@"local.yichen.TencentCapture.result-%d", workerPID]];
}

static BOOL TCResultIsPNG(NSData *png) {
    if (!png.length || png.length > 256 * 1024 * 1024) return NO;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)png, NULL);
    if (!source) return NO;
    CFStringRef type = CGImageSourceGetType(source);
    BOOL valid = type && CFEqual(type, CFSTR("public.png")) &&
        CGImageSourceGetCount(source) == 1 &&
        CGImageSourceGetStatus(source) == kCGImageStatusComplete;
    NSDictionary *properties = valid ? CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL)) : nil;
    uint64_t width = [properties[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedLongLongValue];
    uint64_t height = [properties[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedLongLongValue];
    // Check the declared dimensions before any full decode/cache allocation.
    valid = valid && width && height && width <= (64 * 1024 * 1024) / height;
    CGImageRef image = valid ? CGImageSourceCreateImageAtIndex(source, 0,
        (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES}) : NULL;
    valid = image && CGImageGetWidth(image) > 0 && CGImageGetHeight(image) > 0 &&
        CGImageGetDataProvider(image);
    if (image) CGImageRelease(image);
    CFRelease(source);
    return valid;
}

BOOL TCCaptureExitHasImage(int exitCode) {
    return exitCode == TC_WORKER_EXIT_SUCCESS || exitCode == TC_WORKER_EXIT_SAVE_SUCCESS ||
        exitCode == TC_WORKER_EXIT_PIN_SUCCESS;
}

void TCDiscardCaptureResult(pid_t workerPID) {
    @try { [TCResultBoard(workerPID) releaseGlobally]; }
    @catch (NSException *exception) { NSLog(@"capture_result_cleanup_failed %@", exception.name); }
}

BOOL TCPublishCaptureResult(NSData *png, int exitCode) {
    @try {
        NSPasteboard *board = TCResultBoard(getpid());
        // Clear before validation as well: an invalid attempt cannot leave an
        // old successful result behind if a PID has been reused.
        [board clearContents];
        if (TCCaptureExitHasImage(exitCode) && TCResultIsPNG(png)) {
            NSPasteboardItem *item = [NSPasteboardItem new];
            BOOL ready = [item setData:png forType:NSPasteboardTypePNG] &&
                [item setString:@(exitCode).stringValue forType:TCResultExitType];
            if (ready && [board writeObjects:@[item]]) return YES;
        }
    } @catch (NSException *exception) {
        NSLog(@"capture_result_publish_failed %@", exception.name);
    }
    TCDiscardCaptureResult(getpid());
    return NO;
}

NSData *TCConsumeCaptureResult(pid_t workerPID, int exitCode) {
    if (workerPID <= 0) return nil;
    NSData *result = nil;
    @try {
        NSPasteboard *board = TCResultBoard(workerPID);
        if (TCCaptureExitHasImage(exitCode)) {
            NSArray<NSPasteboardItem *> *items = board.pasteboardItems;
            if (items.count == 1) {
                NSPasteboardItem *item = items.firstObject;
                NSString *recordedExit = [item stringForType:TCResultExitType];
                NSData *png = [item dataForType:NSPasteboardTypePNG];
                if ([recordedExit isEqualToString:@(exitCode).stringValue] && TCResultIsPNG(png))
                    result = [png copy];
            }
        }
    } @catch (NSException *exception) {
        NSLog(@"capture_result_consume_failed %@", exception.name);
    } @finally {
        TCDiscardCaptureResult(workerPID);
    }
    return result;
}
