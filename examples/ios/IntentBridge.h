#import "ShipmentService.h"

NS_ASSUME_NONNULL_BEGIN
static inline NAPPilot * _Nullable NAPIntentPilot(void) {
    NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
        return ShipmentService.demoSignedIn && [identifier isEqual:@"shipment.lookup"];
    }];
    return NAPInstallForSource(pilot, ShipmentService.shared, @"appIntent", NULL) ? pilot : nil;
}
NS_ASSUME_NONNULL_END
