#import "PilotChat.h"
#import "ShipmentAI.h"

// Intercept every request, including requests to production-shaped fixture URLs.
static NSData *response;
static NSInteger status;
static NSUInteger posts;
static BOOL stalled;
static BOOL stopped;

@interface ChatProtocol : NSURLProtocol
@end
@implementation ChatProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    NSURLRequest *request = self.request;
    BOOL messages = [request.URL.path hasSuffix:@"messages"];
    NSCAssert([request.HTTPMethod isEqual:@"POST"], @"Method");
    if (messages) {
        NSCAssert([[request valueForHTTPHeaderField:@"x-api-key"] isEqual:@"fixture"], @"Key");
        NSCAssert([request valueForHTTPHeaderField:@"anthropic-version"], @"Version");
    } else {
        NSCAssert([[request valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer fixture"], @"Bearer");
    }
    NSData *body = request.HTTPBody;
    if (!body && request.HTTPBodyStream) {
        NSInputStream *stream = request.HTTPBodyStream;
        [stream open];
        body = [NSJSONSerialization dataWithJSONObject:
            [NSJSONSerialization JSONObjectWithStream:stream options:0 error:NULL] options:0 error:NULL];
        [stream close];
    }
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
    NSCAssert([json[@"model"] isEqual:@"fixture-model"] && [json[@"stream"] isEqual:@NO], @"Model");
    NSCAssert([[json[@"messages"] lastObject][@"content"] isEqual:@"上个月买的耳机到哪了？"], @"Query");
    NSCAssert([json[@"tools"] count] == 2, @"One visible tool and one clarification tool");
    NSDictionary *tool = json[@"tools"][0];
    if (!messages) tool = tool[@"function"];
    NSDictionary *schema = tool[messages ? @"input_schema" : @"parameters"];
    NSCAssert([tool[@"name"] isEqual:@"shipment_lookup"] && !tool[@"outputSchema"] &&
              !tool[@"capabilityID"] && [schema[@"properties"][@"period"][@"enum"] isEqual:@[@"lastMonth"]],
              @"Tool did not preserve host policy");
    @synchronized (ChatProtocol.class) { posts++; }
    if (stalled) return;
    NSHTTPURLResponse *http = [[NSHTTPURLResponse alloc] initWithURL:request.URL statusCode:status
        HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type": @"application/json"}];
    [self.client URLProtocol:self didReceiveResponse:http cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:response];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {
    @synchronized (ChatProtocol.class) { stopped = YES; }
}
@end

@interface LocalChat : NAPChatProvider
@end
@implementation LocalChat
- (NSURLSessionConfiguration *)configuration {
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.protocolClasses = @[ChatProtocol.class];
    return config;
}
@end

static NSDictionary *Call(NSString *name, NSString *arguments) {
    return @{@"id": @"fixture", @"type": @"function",
             @"function": @{@"name": name, @"arguments": arguments}};
}

static NSDictionary *Choice(NSString *reason, NSArray *calls) {
    NSMutableDictionary *message = [@{@"role": @"assistant", @"content": NSNull.null} mutableCopy];
    if (calls) message[@"tool_calls"] = calls;
    return @{@"choices": @[@{@"message": message, @"finish_reason": reason}]};
}

static void Wait(BOOL (^done)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:4];
    while (!done() && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    NSCAssert(done(), @"Timed out");
}

static void Check(NSString *endpoint, id payload, NSInteger http, NSInteger expected) {
    status = http;
    response = [payload isKindOfClass:NSData.class] ? payload :
        [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
    NAPChatFormat format = [endpoint hasSuffix:@"messages"] ? NAPClaudeMessages : NAPChatCompletions;
    LocalChat *chat = [[LocalChat alloc] initWithEndpoint:[NSURL URLWithString:endpoint]
        model:@"fixture-model" format:format credential:^NSString *{ return @"fixture"; }];
    ShipmentService *orders = [ShipmentService new];
    NAPAssistant *assistant = ShipmentAssistantWithProvider(orders, ^BOOL(NSString *identifier) {
        return YES;
    }, chat);
    __block BOOL done = NO;
    __block BOOL reviewed = NO;
    NSUInteger before = posts;
    [assistant submit:@"上个月买的耳机到哪了？" review:^(NSString *identifier, NAPFields *args, NAPReviewDecision decide) {
        NSCAssert(!reviewed && !expected && !orders.lookupCount, @"Unexpected proposal");
        reviewed = YES;
        decide(YES);
    } completion:^(NAPFields *output, NSError *error) {
        NSCAssert(!done && error.code == expected, @"Expected %ld, received %@", (long)expected, error);
        NSCAssert(expected ? !output : [output[@"status"] isEqual:@"运输中"], @"Wrong native result");
        done = YES;
    }];
    if (stalled) {
        Wait(^BOOL{ @synchronized (ChatProtocol.class) { return posts > before; } });
        [assistant cancel];
        Wait(^BOOL{ @synchronized (ChatProtocol.class) { return stopped; } });
    }
    Wait(^BOOL{ return done; });
    NSCAssert(orders.lookupCount == (expected ? 0 : 1) && posts == before + 1, @"Extra read or request");
}

int main(void) {
    @autoreleasepool {
        NSString *url = @"https://api.deepseek.com/chat/completions";
        NSString *messages = @"https://api.anthropic.com/v1/messages";
        NSDictionary *call = Call(@"shipment_lookup", @"{\"keyword\":\"耳机\",\"period\":\"lastMonth\"}");
        NSDictionary *ok = Choice(@"tool_calls", @[call]);
        Check(url, ok, 200, 0);
        Check(@"https://api.openai.com/v1/chat/completions", ok, 200, 0);
        Check(@"https://gateway.invalid/custom/v1/chat/completions", ok, 200, 0);
        NSDictionary *use = @{@"type": @"tool_use", @"name": @"shipment_lookup",
                              @"input": @{@"keyword": @"耳机", @"period": @"lastMonth"}};
        Check(messages, @{@"role": @"assistant", @"stop_reason": @"tool_use",
                          @"content": @[@{@"type": @"text", @"text": @"ignored"}, use]}, 200, 0);
        Check(messages, @{@"role": @"assistant", @"stop_reason": @"tool_use",
                          @"content": @[use, use]}, 200, NAPAIInvalidReply);
        Check(url, Choice(@"tool_calls", @[Call(@"nap_request_details",
            @"{\"tool\":\"shipment_lookup\",\"missing\":[\"keyword\"]}")]), 200, NAPAINeedsInput);
        Check(url, Choice(@"stop", nil), 200, NAPAIUnsupported);
        Check(url, Choice(@"length", @[call]), 200, NAPAIInvalidReply);
        Check(url, Choice(@"tool_calls", @[call, call]), 200, NAPAIInvalidReply);
        Check(url, Choice(@"tool_calls", @[Call(@"shipment_lookup",
            @"{\"keyword\":\"鼠标\",\"key\\u0077ord\":\"耳机\",\"period\":\"lastMonth\"}")]), 200, NAPAIInvalidReply);
        Check(url, Choice(@"tool_calls", @[Call(@"unknown", @"{}")]), 200, NAPAIInvalidReply);
        Check(url, [@"{\"choices\":[]," dataUsingEncoding:NSUTF8StringEncoding], 200, NAPAIInvalidReply);
        Check(url, Choice(@"tool_calls", @[Call(@"shipment_lookup",
            @"{\"keyword\":\"耳机\",\"period\":\"lastMonth\",}")]), 200, NAPAIInvalidReply);
        Check(url, @{@"choices": @[ok[@"choices"][0], ok[@"choices"][0]]}, 200, NAPAIInvalidReply);
        Check(url, ok, 401, NAPAIUnavailable);
        Check(url, ok, 429, NAPAIUnavailable);
        Check(url, [NSMutableData dataWithLength:262145], 200, NAPAIUnavailable);
        for (NSString *bad in @[@"http://example.invalid", @"https://example.invalid/?key=example"]) {
            NSCAssert(![[LocalChat alloc] initWithEndpoint:[NSURL URLWithString:bad] model:@"test"
                format:NAPChatCompletions credential:^NSString *{return nil;}], @"Unsafe URL");
        }
        stalled = YES;
        stopped = NO;
        Check(url, ok, 200, NAPAICancelled);
        NSLog(@"PilotChat passed %lu intercepted requests", (unsigned long)posts);
    }
    return 0;
}
