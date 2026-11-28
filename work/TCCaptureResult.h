#ifndef TC_CAPTURE_RESULT_H
#define TC_CAPTURE_RESULT_H

#import <Foundation/Foundation.h>
#include <sys/types.h>

NS_ASSUME_NONNULL_BEGIN

// Only completed copy, save and pin actions carry a screenshot. This channel
// never accesses the general pasteboard. Each worker owns its PID-named board.
// PNG input is limited to 256 MiB and 64 Mi pixels before full decoding.
BOOL TCCaptureExitHasImage(int exitCode);
BOOL TCPublishCaptureResult(NSData * _Nullable png, int exitCode);

// Consumes and releases the board even for missing, invalid or failed results.
// The caller must pass the observed process exit status, not board metadata.
NSData * _Nullable TCConsumeCaptureResult(pid_t workerPID, int exitCode);
void TCDiscardCaptureResult(pid_t workerPID);

NS_ASSUME_NONNULL_END

#endif /* TC_CAPTURE_RESULT_H */
