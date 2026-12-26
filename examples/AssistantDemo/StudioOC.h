#import <Foundation/Foundation.h>
@import NAPCore;
@import PilotAI;

NS_ASSUME_NONNULL_BEGIN

// One local, read-only tool definition shared by the two implementations.
FOUNDATION_EXPORT NSArray<NSDictionary *> *StudioTools(void);

@interface StudioOC : NSObject
@property (nonatomic, readonly) NAPAssistant *assistant;
@property (nonatomic, readonly) NAPPilot *shortcut;
- (nullable instancetype)initWithAuthorize:(BOOL (^)(void))authorize
                                   didRead:(dispatch_block_t)didRead
                                     error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
