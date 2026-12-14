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
    NSCAssert(text.length && tools.count == 1, @"Unexpected request");
    NSDictionary *tool = tools.firstObject;
    NSCAssert(tool.count == 3 && [tool[@"name"] isEqual:@"shipment_lookup"] &&
              tool[@"description"] && !tool[@"capabilityID"] && !tool[@"outputSchema"], @"Leaked metadata");
    NSDictionary *schema = tool[@"inputSchema"];
    NSCAssert([schema[@"properties"][@"period"][@"enum"] isEqual:@[@"lastMonth"]], @"Missing limit");
    self.respond = reply;
    return ^{ self.cancellations++; };
}
@end

@interface SlowShipment : ShipmentService
@property (nonatomic, copy) NAPCompletion pending;
@end
@implementation SlowShipment
- (void)nap_lookupShipment:(NAPFields *)input completion:(NAPCompletion)finish {
    self.pending = finish;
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
        // Check the host against plausible but invented arguments from a provider.
        NAPAssistant *guarded = ShipmentAssistantWithProvider(service, authorize, provider);
        for (NSString *text in @[@"帮我查物流", @"别查上个月买的耳机物流", @"这个月耳机物流",
                                 @"上个月鼠标物流", @"上个月耳机和键盘物流", @"帮我退上个月买的耳机",
                                 @"我上月入手的键盘，快递送到了吗？", @"上月和本月买的耳机发货了吗？"]) {
            [guarded submit:text completion:expect(NAPAINeedsInput, nil)];
            provider.respond(call);
            drain(++expected);
        }
        [demo submit:@"查上个月的物流" completion:^(NAPFields *out, NSError *error) {
            NSCAssert(error.code == NAPAINeedsInput &&
                [error.userInfo[NAPAIMissingFieldsKey] isEqual:@[@"keyword"]], @"Specific follow-up");
            completed++;
        }];
        drain(++expected);
        __block NAPReviewDecision answer;
        NAPProposalReview review = ^(NSString *identifier, NAPFields *input, NAPReviewDecision decide) {
            NSCAssert([identifier isEqual:@"shipment.lookup"] && [args isEqual:input], @"Review mismatch");
            answer = [decide copy];
        };
        void (^begin)(NSInteger) = ^(NSInteger code) {
            answer = nil;
            [assistant submit:@"query" review:review completion:expect(code, code ? nil : @"已签收")];
            provider.respond(call);
            NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:1];
            while (!answer && limit.timeIntervalSinceNow > 0)
                [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
            NSCAssert(answer, @"Expected review");
        };
        begin(NAPAICancelled);
        answer(NO);
        answer(YES);
        drain(++expected);
        begin(NAPAIDenied);
        allowed = NO;
        answer(YES);
        drain(++expected);
        allowed = YES;
        begin(NAPAINeedsInput);
        valid = NO;
        answer(YES);
        drain(++expected);
        valid = YES;
        begin(NAPAICancelled);
        NAPReviewDecision old = answer;
        [assistant invalidateSession];
        [assistant invalidateSession];
        drain(++expected);
        assistant.timeout = 0.1;
        begin(NAPAITimedOut);
        drain(++expected);
        answer(YES);
        assistant.timeout = 15;
        begin(0);
        NSInteger before = provider.calls;
        old(YES);
        NSCAssert(service.lookupCount == 2, @"Unapproved read");
        answer(YES);
        answer(YES);
        drain(++expected);
        NSCAssert(service.lookupCount == 3 && provider.calls == before, @"Review must dispatch only once");

        SlowShipment *slow = [SlowShipment new];
        NAPAssistant *delayed = ShipmentAssistantWithProvider(slow, authorize, provider);
        [delayed submit:@"上个月买的耳机到哪了？" completion:expect(NAPAICancelled, nil)];
        provider.respond(call);
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:1];
        while (!slow.pending && limit.timeIntervalSinceNow > 0)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
        NSCAssert(slow.pending, @"Expected pending native read");
        slow.pending(@{@"status": @"old session"}, nil);
        // The SDK has queued the output, but it has not been delivered to the UI.
        dispatch_async(dispatch_get_main_queue(), ^{ [delayed invalidateSession]; });
        drain(++expected);
        slow.pending = nil;
        [guarded submit:@"请问我上个月入手的蓝牙耳机，包裹到货了吗？" completion:expect(0, @"已签收")];
        provider.respond(call);
        drain(++expected);
        NSLog(@"PilotAI passed %d request completions", completed);
    }
    return 0;
}
