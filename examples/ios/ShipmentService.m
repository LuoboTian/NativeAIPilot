#import "ShipmentService.h"

@implementation ShipmentService
+ (ShipmentService *)shared {
    static ShipmentService *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [ShipmentService new]; });
    return instance;
}

+ (BOOL)demoSignedIn {
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"DemoSignedOut"];
}

+ (void)setDemoSignedIn:(BOOL)enabled {
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:@"DemoSignedOut"];
}

- (instancetype)init {
    if ((self = [super init])) {
        _status = @"运输中";
        _account = @"A";
        _calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        _calendar.timeZone = NSTimeZone.localTimeZone;
        _today = [NSDate date];
    }
    return self;
}

// Fictional records only. A real service must authenticate and scope its own query.
- (void)nap_lookupShipment:(NAPFields *)input completion:(NAPCompletion)finish {
    _lookupCount++;
    if (![input[@"period"] isEqual:@"lastMonth"] || !input[@"keyword"].length) {
        finish(nil, [NSError errorWithDomain:@"DemoShipment" code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"请输入商品名称并选择上个月"}]);
        return;
    }
    NSDate *end = nil;
    [_calendar rangeOfUnit:NSCalendarUnitMonth startDate:&end interval:NULL forDate:_today];
    NSDate *start = [_calendar dateByAddingUnit:NSCalendarUnitMonth value:-1 toDate:end options:0];
    NSArray *orders = self.records ?: @[
        @{@"account": @"A", @"item": @"耳机", @"date": start, @"status": self.status},
        @{@"account": @"B", @"item": @"耳机", @"date": start, @"status": @"已发货"},
        @{@"account": @"A", @"item": @"键盘", @"date": end, @"status": @"已发货"},
        @{@"account": @"A", @"item": @"鼠标", @"date": start, @"status": @"已发货"},
        @{@"account": @"A", @"item": @"鼠标", @"date": start, @"status": @"已签收"}
    ];
    NSString *status = nil;
    for (NSDictionary *order in orders) {
        NSDate *date = order[@"date"];
        if (![self.account isEqual:order[@"account"]] || ![order[@"item"] isEqual:input[@"keyword"]] ||
            [date compare:start] == NSOrderedAscending || [date compare:end] != NSOrderedAscending) continue;
        if (status) {
            finish(@{@"status": @"找到多笔订单，请进一步指定订单"}, nil);
            return;
        }
        status = order[@"status"];
    }
    finish(@{@"status": status ?: @"未找到订单"}, nil);
}
@end
