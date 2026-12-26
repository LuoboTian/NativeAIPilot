#import "IndexMetrics.h"

#if DEBUG && NAP_DEVICE_QA
#if __has_include(<PilotDebug/PilotDebug-Swift.h>)
#import <PilotDebug/PilotDebug-Swift.h>
#else
@import PilotDebug;
#endif

@implementation NAPIndexMetrics
- (NAPPilotModule *)module {
    return [[NAPPilotModule alloc] initWithID:@"index" version:@"2.0.0"
                                 dependencies:@[] object:self fields:[NSSet setWithObject:@"documents"]];
}
@end
#endif
