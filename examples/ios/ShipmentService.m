#import "ShipmentService.h"

@implementation ShipmentService
- (instancetype)init {
    if ((self = [super init])) _status = @"运输中";
    return self;
}

- (void)nap_lookupShipment:(NAPFields *)input completion:(NAPCompletion)finish {
    _lookupCount++;
    BOOL found = [input[@"keyword"] isEqual:@"耳机"] && [input[@"period"] isEqual:@"lastMonth"];
    finish(@{@"status": found ? self.status : @"未找到订单"}, nil);
}
@end
