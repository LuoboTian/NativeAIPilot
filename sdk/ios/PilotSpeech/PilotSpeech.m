#import "PilotSpeech.h"
#if TARGET_OS_IOS
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>

NSErrorDomain const NAPSpeechErrorDomain = @"org.nativeaipilot.speech";

@implementation PilotSpeech {
    NSLocale *_locale;
    SFSpeechRecognizer *_recognizer;
    SFSpeechAudioBufferRecognitionRequest *_request;
    SFSpeechRecognitionTask *_task;
    AVAudioEngine *_engine;
    AVAudioSessionCategory _category;
    AVAudioSessionMode _mode;
    AVAudioSessionCategoryOptions _options;
    BOOL _started, _tapped, _recording;
    dispatch_block_t _ready;
    NAPSpeechCompletion _completion;
}

- (instancetype)initWithLocale:(NSLocale *)locale {
    if ((self = [super init])) _locale = [locale copy];
    return self;
}

- (BOOL)startWithReady:(dispatch_block_t)ready completion:(NAPSpeechCompletion)completion {
    NSAssert(NSThread.isMainThread, @"Use the main thread");
    if (_started) return NO;
    _started = YES;
    _ready = [ready copy];
    _completion = [completion copy];
    [self requestAccess];
    return YES;
}

- (void)requestAccess {
    _recognizer = [[SFSpeechRecognizer alloc] initWithLocale:_locale];
    if (!_recognizer.supportsOnDeviceRecognition) {
        [self resolve:nil code:NAPSpeechUnavailable];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            PilotSpeech *session = weakSelf;
            if (!session || !session->_completion) return;
            if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
                [session resolve:nil code:NAPSpeechPermissionDenied];
                return;
            }
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (granted) [weakSelf capture];
                    else [weakSelf resolve:nil code:NAPSpeechPermissionDenied];
                });
            }];
        });
    }];
}

- (void)capture {
    if (!_completion) return;
    if (!_recognizer.supportsOnDeviceRecognition || !_recognizer.available) {
        [self resolve:nil code:NAPSpeechUnavailable];
        return;
    }
    AVAudioSession *audio = AVAudioSession.sharedInstance;
    _category = audio.category;
    _mode = audio.mode;
    _options = audio.categoryOptions;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(interrupted:)
        name:AVAudioSessionInterruptionNotification object:audio];
    if (![audio setCategory:AVAudioSessionCategoryRecord mode:AVAudioSessionModeMeasurement options:0 error:nil]
        || ![audio setActive:YES error:nil] || !audio.inputAvailable) {
        [self resolve:nil code:NAPSpeechAudioFailure];
        return;
    }
    _engine = [AVAudioEngine new];
    AVAudioInputNode *input = _engine.inputNode;
    AVAudioFormat *format = [input outputFormatForBus:0];
    if (!format.channelCount || !format.sampleRate) {
        [self resolve:nil code:NAPSpeechAudioFailure];
        return;
    }
    SFSpeechAudioBufferRecognitionRequest *request = [SFSpeechAudioBufferRecognitionRequest new];
    request.requiresOnDeviceRecognition = YES;
    request.shouldReportPartialResults = NO;
    _request = request;
    __weak typeof(self) weakSelf = self;
    _task = [_recognizer recognitionTaskWithRequest:request
        resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
            if (!result.final && !error) return;
            NSString *text = error ? nil : result.bestTranscription.formattedString;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf resolve:text code:NAPSpeechNoResult];
            });
        }];
    [input installTapOnBus:0 bufferSize:1024 format:format
        block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
            [request appendAudioPCMBuffer:buffer];
        }];
    _tapped = YES;
    if (![_engine startAndReturnError:nil]) {
        [self resolve:nil code:NAPSpeechAudioFailure];
        return;
    }
    [self didStart];
}

- (void)didStart {
    if (!_completion) return;
    _recording = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakSelf finish];
    });
    dispatch_block_t ready = _ready;
    _ready = nil;
    ready();
}

- (void)interrupted:(NSNotification *)note {
    if ([note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan)
        [self resolve:nil code:NAPSpeechInterrupted];
}

- (void)stopAudio {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_engine stop];
    if (_tapped) [_engine.inputNode removeTapOnBus:0];
    _tapped = NO;
    _engine = nil;
    _recording = NO;
    if (_category) {
        AVAudioSession *audio = AVAudioSession.sharedInstance;
        [audio setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
        [audio setCategory:_category mode:_mode options:_options error:nil];
        _category = nil;
    }
}

- (void)finish {
    if (!_recording) return;
    [self stopAudio];
    [_request endAudio];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [weakSelf resolve:nil code:NAPSpeechNoResult];
    });
}

- (void)resolve:(NSString *)text code:(NAPSpeechError)code {
    NAPSpeechCompletion completion = _completion;
    if (!completion) return;
    [self cancel];
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (text.length) completion(text, nil);
    else completion(nil, [NSError errorWithDomain:NAPSpeechErrorDomain code:code userInfo:nil]);
}

- (void)cancel {
    _started = YES;
    _completion = nil;
    _ready = nil;
    [self stopAudio];
    [_task cancel];
    _task = nil;
    _request = nil;
    _recognizer = nil;
}

- (void)dealloc {
    [self stopAudio];
    [_task cancel];
}
@end
#endif
