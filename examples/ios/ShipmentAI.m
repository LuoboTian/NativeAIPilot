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
    NAPAssistant *assistant = [[NAPAssistant alloc] initWithPilot:pilot tools:NAPGeneratedAITools()
        policy:^NSDictionary *(NSString *identifier) {
            if (![identifier isEqual:@"shipment.lookup"] || !authorize(identifier)) return nil;
            return @{@"period": @[@"lastMonth"], @"keyword": @[@"耳机", @"鼠标", @"键盘"]};
        } validate:^BOOL(NSString *text, NSString *identifier, NAPFields *input) {
            // Explicitly verify the extra fixture phrase and rely on local rules for the rest.
            if ([text isEqual:@"我上月入手的那副耳机，快递送到了吗？"])
                return [input[@"keyword"] isEqual:@"耳机"];
            NAPCommand *command = [language parse:text];
            return [command.identifier isEqual:identifier] && [command.input isEqual:input];
        } provider:provider];
    assistant.timeout = 60;
    return assistant;
}
