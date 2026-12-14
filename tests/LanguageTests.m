#import "ShipmentLanguage.h"
#import "ShipmentService.h"

int main(void) {
    @autoreleasepool {
        PilotNLU *language = ShipmentLanguage();
        for (NSString *text in @[@"帮我查一下上个月买的耳机物流",
                                 @"帮我找到上个月购买的耳机，查看一下物流信息。",
                                 @" 上月的蓝牙耳机到哪了？ "]) {
            NAPCommand *command = [language parse:text];
            NSCAssert([command.identifier isEqual:@"shipment.lookup"], @"%@", text);
            NSCAssert(([command.input isEqual:@{@"keyword": @"耳机", @"period": @"lastMonth"}]), @"%@", text);
        }
        for (NSString *text in @[@"", @"  ", @"查一下耳机物流", @"查上个月物流", @"上个月买的耳机",
                                 @"上个月买的电脑物流", @"这个月的耳机物流", @"不要查上个月的耳机物流",
                                 @"上个月的耳机物流，然后退款", @"上个月的鼠标和耳机物流",
                                 [@"上个月的耳机物流" stringByPaddingToLength:257 withString:@" " startingAtIndex:0]]) {
            NSCAssert(![language parse:text], @"Unexpected command: %@", text);
        }
        NSError *error = nil;
        NAPRule *bad = [[NAPRule alloc] initWithID:@"bad" pattern:@"(" aliases:@{} error:&error];
        NSCAssert(!bad && error, @"Invalid pattern");
        NAPRule *one = [[NAPRule alloc] initWithID:@"one" pattern:@"test" aliases:@{} error:NULL];
        NAPRule *two = [[NAPRule alloc] initWithID:@"two" pattern:@"test" aliases:@{} error:NULL];
        PilotNLU *ambiguous = [[PilotNLU alloc] initWithRules:@[one, two]];
        NSCAssert(![ambiguous parse:@"test"], @"Ambiguous commands must not dispatch");
        PilotNLU *duplicate = [[PilotNLU alloc] initWithRules:@[one, one]];
        NSCAssert([[duplicate parse:@"test"].identifier isEqual:@"one"], @"Same command");

        ShipmentService *service = [ShipmentService new];
        __block BOOL signedIn = YES;
        NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
            return signedIn;
        }];
        NSCAssert(NAPInstallGenerated(pilot, service, &error), @"%@", error);
        NSDictionary *cases = @{@"上个月的耳机物流": @"运输中", @"上个月买的键盘到哪里了": @"未找到订单",
                                @"查询上月鼠标的快递": @"找到多笔订单，请进一步指定订单"};
        __block NSUInteger replies = 0;
        for (NSString *text in cases) {
            NAPCommand *command = [language parse:text];
            NSCAssert(command, @"Missing command: %@", text);
            [pilot execute:command.identifier input:command.input completion:^(NAPFields *output, NSError *failure) {
                NSCAssert(!failure && [output[@"status"] isEqual:cases[text]], @"%@", text);
                replies++;
            }];
        }
        signedIn = NO;
        NAPCommand *command = [language parse:@"上个月的耳机物流"];
        [pilot execute:command.identifier input:command.input completion:^(NAPFields *output, NSError *failure) {
            NSCAssert(!output && failure.code == NAPErrorDenied, @"Must reauthorize");
            replies++;
        }];
        NSCAssert(replies == 4 && service.lookupCount == 3, @"Unexpected dispatch count");
        NSLog(@"Offline language tests passed");
    }
    return 0;
}
