#import <Foundation/Foundation.h>

#if DEBUG && NAP_DEVICE_QA
@class NAPPilotModule;

NS_ASSUME_NONNULL_BEGIN
/// Keep this projection alive in the QA host. Register and update it on the main thread.
@interface NAPIndexMetrics : NSObject
@property(nonatomic) NSInteger documents;
- (NAPPilotModule *)module;
@end
NS_ASSUME_NONNULL_END
#endif
