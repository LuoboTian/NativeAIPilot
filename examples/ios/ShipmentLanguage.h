#import "PilotNLU.h"

/// Local vocabulary for the fictional inventory. Keep language policy in the host.
static inline NSDictionary *ShipmentAliases(void) {
    return @{@"period": @{@"上个月": @"lastMonth", @"上月": @"lastMonth"},
             @"keyword": @{@"耳机": @"耳机", @"蓝牙耳机": @"耳机",
                           @"鼠标": @"鼠标", @"键盘": @"键盘"}};
}

static inline PilotNLU *ShipmentLanguage(void) {
    NSString *pattern =
        @"(?:请)?(?:帮我|给我|我想)?(?:查一下|查查|查询|查|看看|查看|找到)?"
        @"(?<period>上个月|上月)(?:购买的|买的|下单的|的)?"
        @"(?<keyword>[一-龥]{1,16}?)(?:的)?"
        @"(?:[，,]?(?:帮我)?(?:查一下|查看一下|查看|看看|查查|查)?(?:物流信息|物流|快递)|到哪了|到哪里了)"
        @"[。？?！!]?";
    NAPRule *lookup = [[NAPRule alloc] initWithID:@"shipment.lookup" pattern:pattern
        aliases:ShipmentAliases() error:NULL];
    NSCAssert(lookup, @"Invalid shipment pattern");
    return [[PilotNLU alloc] initWithRules:lookup ? @[lookup] : @[]];
}
