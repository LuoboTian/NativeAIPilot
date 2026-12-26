#import <Foundation/Foundation.h>
#if DEBUG && NAP_DEVICE_QA
#import "OCPanel.h"

NS_ASSUME_NONNULL_BEGIN
@interface StreamAdapters : NSObject
+ (NSArray<NSObject *> *)modulesForNetwork:(NSObject *)network cache:(NSObject *)cache
    NS_SWIFT_NAME(modules(network:cache:));
@end
NS_ASSUME_NONNULL_END
#endif
