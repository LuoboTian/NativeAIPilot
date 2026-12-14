#import "ShipmentService.h"

static NAPFields *query;
static void expect(NAPPilot *pilot, NSString *name, NAPFields *input, NSString *status, NSInteger code) {
    __block int calls = 0;
    [pilot execute:name input:input completion:^(NAPFields *data, NSError *error) {
        calls++;
        NSCAssert(error.code == code, @"Unexpected error for %@: %@", name, error);
        NSCAssert(status ? [data[@"status"] isEqual:status] : !data, @"Unexpected result: %@", data);
    }];
    NSCAssert(calls == 1, @"Expected exactly one synchronous result for this fixture");
}

int main(void) {
    @autoreleasepool {
        query = @{@"keyword": @"耳机", @"period": @"lastMonth"};
        __block BOOL allowed = NO;
        NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
            return allowed;
        }];
        ShipmentService *service = [ShipmentService new];
        NSError *error = nil;
        NSCAssert(NAPInstallGenerated(pilot, service, &error), @"%@", error);
        expect(pilot, @"shipment.lookup", query, nil, NAPErrorDenied);
        allowed = YES;
        expect(pilot, @"missing", query, nil, NAPErrorUnknownCapability);
        expect(pilot, @"shipment.lookup", @{}, nil, NAPErrorInvalidInput);
        expect(pilot, @"shipment.lookup", (id)@{@"keyword": @1, @"period": @"lastMonth"}, nil, NAPErrorInvalidInput);
        expect(pilot, @"shipment.lookup", @{@"keyword": @"耳机", @"period": @"lastMonth", @"extra": @"x"}, nil, NAPErrorInvalidInput);
        NSCAssert(service.lookupCount == 0, @"Invalid requests reached handler");
        expect(pilot, @"shipment.lookup", query, @"运输中", 0);
        service.status = @"已签收";
        expect(pilot, @"shipment.lookup", query, @"已签收", 0);
        allowed = NO;
        expect(pilot, @"shipment.lookup", query, nil, NAPErrorDenied);
        NSCAssert(service.lookupCount == 2, @"Authorization must be rechecked");
        allowed = YES;

        NAPCapability *manual = [[NAPCapability alloc] initWithID:@"manual" title:@"Manual"
            inputKeys:@[@"keyword", @"period"] outputKeys:@[@"status"]
            handler:^(NAPFields *input, NAPCompletion finish) {
                [service nap_lookupShipment:input completion:finish];
                finish(nil, nil);
            }];
        NSCAssert((![pilot registerCapabilities:@[manual, manual] error:&error] && error.code == NAPErrorDuplicate), @"Duplicate");
        expect(pilot, @"manual", query, nil, NAPErrorUnknownCapability);
        NSCAssert([pilot registerCapabilities:@[manual] error:&error], @"%@", error);
        expect(pilot, @"manual", query, @"已签收", 0);
        NSCAssert(!NAPInstallGenerated(pilot, service, &error) && error.code == NAPErrorDuplicate, @"Duplicate install");

        service.account = @"B";
        expect(pilot, @"shipment.lookup", query, @"已发货", 0);
        service.account = @"A";
        expect(pilot, @"shipment.lookup", @{@"keyword": @"键盘", @"period": @"lastMonth"}, @"未找到订单", 0);
        expect(pilot, @"shipment.lookup", @{@"keyword": @"鼠标", @"period": @"lastMonth"}, @"找到多笔订单，请进一步指定订单", 0);
        // One second before January starts in UTC+8 belongs to December.
        service.today = [NSDate dateWithTimeIntervalSince1970:1736870400];
        service.records = @[@{@"account": @"A", @"item": @"耳机", @"status": @"跨年",
                              @"date": [NSDate dateWithTimeIntervalSince1970:1735660799]}];
        service.calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:8 * 3600];
        expect(pilot, @"shipment.lookup", query, @"跨年", 0);
        service.calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:9 * 3600];
        expect(pilot, @"shipment.lookup", query, @"未找到订单", 0);

        __block NAPCompletion pending;
        NAPCapability *delayed = [[NAPCapability alloc] initWithID:@"delayed" title:@"Delayed"
            inputKeys:@[] outputKeys:@[@"status"]
            handler:^(NAPFields *input, NAPCompletion finish) { pending = finish; }];
        NSCAssert([pilot registerCapabilities:@[delayed] error:&error], @"%@", error);
        __block int replies = 0;
        [pilot execute:@"delayed" input:@{} completion:^(NAPFields *data, NSError *failure) {
            NSCAssert(failure.code == NAPErrorInvalidOutput && !data, @"Output contract");
            replies++;
        }];
        dispatch_apply(32, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t i) { pending(@{}, nil); });
        NSCAssert(replies == 1, @"Concurrent completion");
        puts("NAPCore and generated bindings passed");
    }
    return 0;
}
