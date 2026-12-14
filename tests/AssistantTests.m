#import "ShipmentAI.h"
#import "NAPAITools.h"

@interface TestProvider : NSObject <NAPModelProvider>
@property (nonatomic, copy) NAPModelReply respond;
@property (nonatomic) NSInteger calls;
@property (nonatomic) NSInteger cancellations;
@end
@implementation TestProvider
- (dispatch_block_t)proposeForText:(NSString *)text tools:(NSArray<NSDictionary *> *)tools
                            reply:(NAPModelReply)reply {
    self.calls++;
    NSCAssert([text isEqual:@"query"] && tools.count == 1, @"Unexpected request");
    NSDictionary *tool = tools.firstObject;
    NSCAssert(tool.count == 3 && [tool[@"name"] isEqual:@"shipment_lookup"] &&
              tool[@"description"] && !tool[@"capabilityID"] && !tool[@"outputSchema"], @"Leaked metadata");
    NSDictionary *schema = tool[@"inputSchema"];
    NSCAssert([schema[@"properties"][@"period"][@"enum"] isEqual:@[@"lastMonth"]], @"Missing limit");
    self.respond = reply;
    return ^{ self.cancellations++; };
}
@end

static int completed;
static NAPCompletion expect(NSInteger code, NSString *status) {
    return ^(NAPFields *output, NSError *error) {
        NSCAssert(NSThread.isMainThread && error.code == code, @"Expected %ld, got %@", (long)code, error);
        NSCAssert(status ? [status isEqual:output[@"status"]] : !output, @"Unexpected result %@", output);
        completed++;
    };
}

static void drain(int count) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:2];
    while (completed < count && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    NSCAssert(completed == count, @"Unexpected callback count %d", completed);
}

int main(void) {
    @autoreleasepool {
        ShipmentService *service = [ShipmentService new];
        __block BOOL allowed = YES;
        __block BOOL valid = YES;
        __block BOOL signedIn = YES;
        NAPAuthorizer authorize = ^BOOL(NSString *identifier) { return signedIn; };
        NAPAssistant *demo = ShipmentAssistant(service, authorize);
        [demo submit:@"我上月入手的那副耳机，快递送到了吗？" completion:expect(0, @"运输中")];
        drain(1);
        [demo submit:@"帮我查物流" completion:expect(NAPAINeedsInput, nil)];
        drain(2);
        [demo submit:@"别查耳机物流" completion:expect(NAPAIUnsupported, nil)];
        drain(3);
        NSCAssert(service.lookupCount == 1, @"Unexpected fixture execution");

        TestProvider *provider = [TestProvider new];
        NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:authorize];
        NSCAssert(NAPInstallForSource(pilot, service, @"ai", NULL), @"AI registry");
        NAPAssistant *assistant = [[NAPAssistant alloc] initWithPilot:pilot tools:NAPGeneratedAITools()
            policy:^NSDictionary *(NSString *identifier) {
                return allowed ? @{@"period": @[@"lastMonth"]} : nil;
            } validate:^BOOL(NSString *text, NSString *identifier, NAPFields *args) {
                return valid && [identifier isEqual:@"shipment.lookup"];
            } provider:provider];
        NAPFields *args = @{@"keyword": @"耳机", @"period": @"lastMonth"};
        NSDictionary *call = @{@"kind": @"call", @"tool": @"shipment_lookup", @"arguments": args};
        int expected = completed;
        for (NSDictionary *bad in @[
            @{@"kind": @"call", @"tool": @"shipment.lookup", @"arguments": args},
            @{@"kind": @"call", @"tool": @"app_only", @"arguments": args},
            @{@"kind": @"call", @"tool": @"shipment_lookup", @"arguments": args, @"source": @"app"},
            @{@"kind": @"call", @"tool": @"shipment_lookup", @"arguments": @{@"keyword": @"耳机"}},
            @{@"kind": @"call", @"tool": @"shipment_lookup", @"arguments": @{@"keyword": @1, @"period": @"lastMonth"}},
            @{@"kind": @"call", @"tool": @"shipment_lookup", @"arguments": @{@"keyword": @"耳机", @"period": @"today"}},
            @{@"kind": @"call", @"tool": @"shipment_lookup", @"arguments": @{@"keyword": @"耳机", @"period": @"lastMonth", @"account": @"B"}},
            @{@"kind": @"clarify", @"tool": @"shipment_lookup", @"missing": @[@"account"]},
            @{@"calls": @[call, call]}, @{@"status": @"已签收"}
        ]) {
            [assistant submit:@"query" completion:expect(NAPAIInvalidReply, nil)];
            provider.respond(bad);
            provider.respond(call);
            drain(++expected);
        }
        [assistant submit:@"query" completion:expect(NAPAIDenied, nil)];
        allowed = NO;
        provider.respond(call);
        drain(++expected);
        NSInteger calls = provider.calls;
        [assistant submit:@"query" completion:expect(NAPAIDenied, nil)];
        drain(++expected);
        NSCAssert(provider.calls == calls, @"Provider called without visible tools");
        allowed = YES;
        signedIn = NO;
        [assistant submit:@"query" completion:expect(NAPAIDenied, nil)];
        provider.respond(call);
        drain(++expected);
        signedIn = YES;
        valid = NO;
        [assistant submit:@"query" completion:expect(NAPAINeedsInput, nil)];
        provider.respond(call);
        drain(++expected);
        valid = YES;
        [assistant submit:@"query" completion:expect(NAPAICancelled, nil)];
        NAPModelReply stale = provider.respond;
        [assistant submit:@"query" completion:expect(NAPAIUnavailable, nil)];
        stale(call);
        provider.respond(nil);
        expected += 2;
        drain(expected);
        NSCAssert(provider.cancellations == 1 && service.lookupCount == 1, @"Superseded or denied dispatch");
        service.status = @"已签收";
        [assistant submit:@"query" completion:expect(0, @"已签收")];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            provider.respond(call);
            provider.respond(call);
        });
        drain(++expected);
        NSCAssert(service.lookupCount == 2, @"Expected one authorized dispatch");
        NSLog(@"PilotAI passed %d request completions", completed);
    }
    return 0;
}
