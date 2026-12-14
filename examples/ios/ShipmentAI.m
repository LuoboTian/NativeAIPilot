#import "ShipmentAI.h"
#import "ShipmentLanguage.h"
#import "NAPAITools.h"

@interface ShipmentFixtureProvider : NSObject <NAPModelProvider>
@end

@implementation ShipmentFixtureProvider
- (dispatch_block_t)proposeForText:(NSString *)text tools:(NSArray<NSDictionary *> *)tools
                            reply:(NAPModelReply)reply {
    NSString *name = tools.firstObject[@"name"];
    if ([text isEqual:@"帮我查物流"]) {
        reply(@{@"kind": @"clarify", @"tool": name, @"missing": @[@"keyword", @"period"]});
        return nil;
    }
    if ([text isEqual:@"查上个月的物流"]) {
        reply(@{@"kind": @"clarify", @"tool": name, @"missing": @[@"keyword"]});
        return nil;
    }
    NSDictionary *samples = @{
        @"我上月入手的那副耳机，快递送到了吗？": @"耳机",
        @"帮我查一下上个月买的耳机物流": @"耳机",
        @"上个月买的鼠标到哪了？": @"鼠标",
        @"上月键盘物流": @"键盘",
        @"上个月买的耳机到哪了？": @"耳机",
        @"上个月买的键盘到哪了？": @"键盘"
    };
    NSString *item = samples[text];
    if (item) {
        reply(@{@"kind": @"call", @"tool": name,
                @"arguments": @{@"keyword": item, @"period": @"lastMonth"}});
    } else {
        reply(@{@"kind": @"unsupported"});
    }
    return nil;
}
@end

NAPAssistant *ShipmentAssistant(ShipmentService *service, NAPAuthorizer authorize) {
    return ShipmentAssistantWithProvider(service, authorize, [ShipmentFixtureProvider new]);
}

NAPAssistant *ShipmentAssistantWithProvider(ShipmentService *service, NAPAuthorizer authorize,
                                            id<NAPModelProvider> provider) {
    NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:authorize];
    if (!NAPInstallForSource(pilot, service, @"ai", NULL)) return nil;
    PilotNLU *language = ShipmentLanguage();
    // Keep the extra phrasing limited to reviewed AI proposals. Verify both fields locally.
    NAPRule *delivery = [[NAPRule alloc] initWithID:@"shipment.lookup"
        pattern:@"(?:请问|帮我看看|帮我查下)?(?:我)?(?<period>上个月|上月)"
                @"(?:入手|买|购买|下单)的(?:那副|那个|那件|那把)?(?<keyword>[一-龥]{1,16})"
                @"[，,]?(?:快递|包裹|物流)?(?:送到了吗|到货了吗|发货了吗|到哪儿了|什么时候到)[？?。]?"
        aliases:ShipmentAliases() error:NULL];
    PilotNLU *reviewed = [[PilotNLU alloc] initWithRules:delivery ? @[delivery] : @[]];
    NAPAssistant *assistant = [[NAPAssistant alloc] initWithPilot:pilot tools:NAPGeneratedAITools()
        policy:^NSDictionary *(NSString *identifier) {
            if (![identifier isEqual:@"shipment.lookup"] || !authorize(identifier)) return nil;
            return @{@"period": @[@"lastMonth"], @"keyword": @[@"耳机", @"鼠标", @"键盘"]};
        } validate:^BOOL(NSString *text, NSString *identifier, NAPFields *input) {
            NAPCommand *command = [language parse:text] ?: [reviewed parse:text];
            return [command.identifier isEqual:identifier] && [command.input isEqual:input];
        } provider:provider];
    assistant.timeout = 60;
    return assistant;
}
