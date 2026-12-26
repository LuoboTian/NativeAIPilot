#import "Adapters.h"
#if DEBUG && NAP_DEVICE_QA
@import PilotDebug;

@implementation StreamAdapters
+ (NSObject *)indexModule:(NAPIndexMetrics *)index { return [index module]; }
+ (NSArray<NSObject *> *)modulesForNetwork:(NSObject *)network cache:(NSObject *)cache {
    return @[
        [[NAPPilotModule alloc] initWithID:@"network" version:@"2.1.0" dependencies:@[@"account"]
                                   object:network fields:[NSSet setWithArray:@[@"generation", @"requests"]]],
        [[NAPPilotModule alloc] initWithID:@"cache" version:@"1.2.0" dependencies:@[@"network"]
                                   object:cache fields:[NSSet setWithArray:@[@"generation", @"hits"]]]
    ];
}
@end
#endif
