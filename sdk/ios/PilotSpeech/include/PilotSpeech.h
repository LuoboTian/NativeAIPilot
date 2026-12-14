#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

#if TARGET_OS_IOS
NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, NAPSpeechError) {
    NAPSpeechUnavailable = 1,
    NAPSpeechPermissionDenied,
    NAPSpeechAudioFailure,
    NAPSpeechNoResult,
    NAPSpeechInterrupted
};
FOUNDATION_EXPORT NSErrorDomain const NAPSpeechErrorDomain;
typedef void (^NAPSpeechCompletion)(NSString * _Nullable transcript, NSError * _Nullable error);

/// One utterance per instance. Retain until completion. All calls and callbacks
/// use the main thread. The host grants exclusive audio session use during capture.
@interface PilotSpeech : NSObject
- (instancetype)initWithLocale:(NSLocale *)locale;
- (instancetype)init NS_UNAVAILABLE;
/// Requests permissions, then signals ready once recording starts.
/// Returns NO if this instance has already been started or cancelled.
- (BOOL)startWithReady:(dispatch_block_t)ready completion:(NAPSpeechCompletion)completion;
/// Stop capture and wait for a final transcript. Ignored before ready.
- (void)finish;
/// Discard pending work without invoking completion.
- (void)cancel;
@end
NS_ASSUME_NONNULL_END
#endif
