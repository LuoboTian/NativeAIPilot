#import <Foundation/Foundation.h>
#if DEBUG && NAP_DEVICE_QA
#import "OCPanel.h"
#import "../SDKAuthor/IndexMetrics.h"

NS_ASSUME_NONNULL_BEGIN
@interface StreamAdapters : NSObject
+ (NSObject *)indexModule:(NAPIndexMetrics *)index;
+ (NSArray<NSObject *> *)modulesForNetwork:(NSObject *)network cache:(NSObject *)cache
    NS_SWIFT_NAME(modules(network:cache:));
@end
NS_ASSUME_NONNULL_END
#endif

#if DEBUG && NAP_BENCHMARK
NS_ASSUME_NONNULL_BEGIN
typedef struct {
    uint64_t footprintBytes;
    uint64_t peakBytes;
} NAPBenchmarkMemory;

NAPBenchmarkMemory NAPReadBenchmarkMemory(void);

@interface OCScaleProbe : NSObject
- (nullable instancetype)initWithCount:(NSInteger)count oversized:(BOOL)oversized;
#if NAP_DEVICE_QA
- (void)startWithCompletion:(void (^)(void))completion NS_SWIFT_NAME(start(completion:));
#endif
@end
NS_ASSUME_NONNULL_END
#endif
