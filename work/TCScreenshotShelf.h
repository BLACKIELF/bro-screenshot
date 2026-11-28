#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
/// All calls must be made on the main thread. Private copies remain local.
@interface TCScreenshotShelf : NSObject
@property(nonatomic, copy, nullable) void (^actionHandler)(NSString *action, NSData *png);
@property(nonatomic, copy, nullable) void (^statusHandler)(NSString *message);
@property(nonatomic) BOOL captureActive;
@property(nonatomic, readonly, nullable) NSData *latestPNG;
@property(nonatomic, readonly) NSInteger count;
@property(nonatomic, readonly) NSArray<NSURL *> *URLs;
@property(nonatomic, readonly) BOOL interactionBusy;
- (instancetype)init;
- (instancetype)initWithDirectoryURL:(NSURL *)directory monitor:(BOOL)monitor;
- (BOOL)addPNG:(NSData *)png error:(NSError * _Nullable * _Nullable)error;
- (void)toggle;
- (void)invalidate;
@end
NS_ASSUME_NONNULL_END
