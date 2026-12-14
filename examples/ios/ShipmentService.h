#import "NAPCore.h"
#import "NAPDeclaration.h"
#ifndef NAP_EXTRACT
#import "NAPGenerated.h"
#endif

NS_ASSUME_NONNULL_BEGIN
@interface ShipmentService : NSObject
#ifndef NAP_EXTRACT
    <NAPGeneratedService>
#endif
@property (class, nonatomic, readonly) ShipmentService *shared;
@property (class, nonatomic) BOOL demoSignedIn;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSString *account;
@property (nonatomic, copy) NSCalendar *calendar;
@property (nonatomic, copy) NSDate *today;
@property (nonatomic, copy, nullable) NSArray<NSDictionary *> *records;
@property (nonatomic, readonly) NSUInteger lookupCount;
- (void)nap_lookupShipment:(NAPFields *)input completion:(NAPCompletion)finish
    NAP_CAPABILITY("shipment.lookup", "查询物流", "keyword,period", "status", "app,ai,appIntent");
@end
NS_ASSUME_NONNULL_END
