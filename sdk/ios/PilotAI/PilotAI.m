#import "PilotAI.h"

NSErrorDomain const NAPAIErrorDomain = @"org.nativeaipilot.ai";

NSString *const NAPAIMissingFieldsKey = @"NAPAIMissingFields";

@interface NAPAIRequest : NSObject
@property (nonatomic, copy) NAPCompletion completion;
@property (nonatomic, copy) dispatch_block_t stop;
@property (nonatomic) BOOL consumed;
@property (nonatomic) BOOL awaitingDecision;
@property (nonatomic, copy) NAPProposalReview review;
@property (nonatomic, copy) NSArray<NSString *> *missing;
@property (nonatomic) NSTimeInterval deadline;
@end
@implementation NAPAIRequest
@end

// The catalog is generated locally. Only the narrowed definition leaves the host.
static NSDictionary *Definition(NSDictionary *entry, NSDictionary *limits) {
    if (!limits || ![entry[@"version"] isEqual:@1] || ![entry[@"effect"] isEqual:@"read"]) return nil;
    NSMutableDictionary *tool = [entry[@"definition"] mutableCopy];
    NSMutableDictionary *schema = [tool[@"inputSchema"] mutableCopy];
    NSMutableDictionary *properties = [schema[@"properties"] mutableCopy];
    for (NSString *field in limits) {
        NSArray *values = limits[field];
        if (!properties[field] || !values.count) return nil;
        properties[field] = @{@"type": @"string", @"enum": [values copy]};
    }
    schema[@"properties"] = [properties copy];
    tool[@"inputSchema"] = [schema copy];
    return [tool copy];
}

static BOOL Accepts(NSDictionary *tool, NSDictionary *arguments) {
    NSDictionary *properties = tool[@"inputSchema"][@"properties"];
    if (!properties || ![arguments isKindOfClass:NSDictionary.class] ||
        properties.count != arguments.count) return NO;
    for (NSString *field in properties) {
        NSString *value = arguments[field];
        NSArray *allowed = properties[field][@"enum"];
        if (![value isKindOfClass:NSString.class] || !value.length ||
            (allowed && ![allowed containsObject:value])) return NO;
    }
    return YES;
}

@implementation NAPAssistant {
    NAPPilot *_pilot;
    NSArray<NSDictionary *> *_tools;
    NAPToolPolicy _policy;
    NAPInputCheck _validate;
    id<NAPModelProvider> _provider;
    NAPAIRequest *_active;
    NSUInteger _generation;
}

- (instancetype)initWithPilot:(NAPPilot *)pilot tools:(NSArray<NSDictionary *> *)tools
                       policy:(NAPToolPolicy)policy validate:(NAPInputCheck)validate
                     provider:(id<NAPModelProvider>)provider {
    if ((self = [super init])) {
        _pilot = pilot;
        _tools = [tools copy];
        _policy = [policy copy];
        _validate = [validate copy];
        _provider = provider;
        _timeout = 15;
    }
    return self;
}

- (void)finish:(NAPAIRequest *)request output:(NAPFields *)output code:(NSInteger)code {
    if (!request || request != _active) return;
    _active = nil;
    NAPCompletion completion = request.completion;
    request.completion = nil;
    dispatch_block_t stop = request.stop;
    request.stop = nil;
    request.review = nil;
    NSUInteger generation = _generation;
    if (stop) stop();
    NSDictionary *details = request.missing ? @{NAPAIMissingFieldsKey: request.missing} : nil;
    NSError *error = code ? [NSError errorWithDomain:NAPAIErrorDomain code:code userInfo:details] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation != self->_generation) {
            completion(nil, [NSError errorWithDomain:NAPAIErrorDomain code:NAPAICancelled userInfo:nil]);
        } else {
            completion(output, error);
        }
    });
}

- (BOOL)current:(NAPAIRequest *)request {
    if (request != _active) return NO;
    if (NSProcessInfo.processInfo.systemUptime < request.deadline) return YES;
    [self finish:request output:nil code:NAPAITimedOut];
    return NO;
}

- (void)invalidateSession {
    NSAssert(NSThread.isMainThread, @"Use the main thread");
    _generation++;
    [self cancel];
}

- (void)cancel {
    NSAssert(NSThread.isMainThread, @"Use the main thread");
    [self finish:_active output:nil code:NAPAICancelled];
}

- (void)submit:(NSString *)text completion:(NAPCompletion)completion {
    [self submit:text review:nil completion:completion];
}

- (void)submit:(NSString *)text review:(NAPProposalReview)review completion:(NAPCompletion)completion {
    NSAssert(NSThread.isMainThread, @"Use the main thread");
    [self cancel];
    NAPAIRequest *request = [NAPAIRequest new];
    _active = request;
    request.completion = completion;
    request.review = review;
    NSTimeInterval duration = isfinite(_timeout) && _timeout > 0 ? MIN(_timeout, 3600) : 15;
    request.deadline = NSProcessInfo.processInfo.systemUptime + duration;
    NSString *query = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!query.length) return [self finish:request output:nil code:NAPAINeedsInput];
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionary];
    NSMutableArray *definitions = [NSMutableArray array];
    for (NSDictionary *entry in _tools) {
        NSDictionary *tool = Definition(entry, _policy(entry[@"capabilityID"]));
        if (!tool) continue;
        NSString *name = tool[@"name"];
        if (snapshot[name]) return [self finish:request output:nil code:NAPAIDenied];
        snapshot[name] = @{@"entry": entry, @"tool": tool};
        [definitions addObject:tool];
    }
    if (!definitions.count) return [self finish:request output:nil code:NAPAIDenied];
    if (!_provider) return [self finish:request output:nil code:NAPAIUnavailable];

    __weak typeof(self) weakSelf = self;
    __weak NAPAIRequest *pending = request;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf finish:pending output:nil code:NAPAITimedOut];
    });
    request.stop = [_provider proposeForText:query tools:[definitions copy] reply:^(NSDictionary *response) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NAPAIRequest *live = pending;
            if (live) [weakSelf receive:response request:live text:query snapshot:snapshot];
        });
    }];
}

- (void)receive:(NSDictionary *)reply request:(NAPAIRequest *)request
           text:(NSString *)text snapshot:(NSDictionary *)snapshot {
    if (![self current:request] || request.consumed) return;
    request.consumed = YES;
    request.stop = nil;
    if (!reply) return [self finish:request output:nil code:NAPAIUnavailable];
    if (![reply isKindOfClass:NSDictionary.class])
        return [self finish:request output:nil code:NAPAIInvalidReply];
    NSString *kind = reply[@"kind"];
    if ([kind isEqual:@"unsupported"] && reply.count == 1)
        return [self finish:request output:nil code:NAPAIUnsupported];
    NSString *name = reply[@"tool"];
    NSDictionary *binding = [name isKindOfClass:NSString.class] ? snapshot[name] : nil;
    if (!binding || reply.count != 3) return [self finish:request output:nil code:NAPAIInvalidReply];
    NSDictionary *tool = binding[@"tool"];
    if ([kind isEqual:@"clarify"]) {
        NSArray *missing = reply[@"missing"];
        NSArray *keys = tool[@"inputSchema"][@"required"];
        if (![missing isKindOfClass:NSArray.class] || !missing.count ||
            [NSSet setWithArray:missing].count != missing.count ||
            ![[NSSet setWithArray:missing] isSubsetOfSet:[NSSet setWithArray:keys]])
            return [self finish:request output:nil code:NAPAIInvalidReply];
        request.missing = [[NSArray alloc] initWithArray:missing copyItems:YES];
        return [self finish:request output:nil code:NAPAINeedsInput];
    }
    NSDictionary *entry = binding[@"entry"];
    NAPFields *args = reply[@"arguments"];
    if (![kind isEqual:@"call"] || !Accepts(tool, args))
        return [self finish:request output:nil code:NAPAIInvalidReply];
    NAPFields *input = [[NSDictionary alloc] initWithDictionary:args copyItems:YES];
    [self evaluate:request text:text entry:entry input:input];
}

- (void)evaluate:(NAPAIRequest *)request text:(NSString *)text
           entry:(NSDictionary *)entry input:(NAPFields *)input {
    if (![self current:request]) return;
    NSString *identifier = entry[@"capabilityID"];
    if (!Accepts(Definition(entry, _policy(identifier)), input))
        return [self finish:request output:nil code:NAPAIDenied];
    if (!_validate(text, identifier, input))
        return [self finish:request output:nil code:NAPAINeedsInput];
    if (![self current:request]) return;
    __weak typeof(self) weakSelf = self;
    NAPProposalReview review = request.review;
    if (review) {
        request.review = nil;
        request.awaitingDecision = YES;
        __weak NAPAIRequest *pending = request;
        review(identifier, input, ^(BOOL approve) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NAPAIRequest *live = pending;
                NAPAssistant *owner = weakSelf;
                if (!live.awaitingDecision || ![owner current:live]) return;
                live.awaitingDecision = NO;
                if (!approve) return [owner finish:live output:nil code:NAPAICancelled];
                // Recheck the original proposal against live policy and business rules.
                [owner evaluate:live text:text entry:entry input:input];
            });
        });
        return;
    }
    [_pilot execute:identifier input:input completion:^(NAPFields *output, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NAPAssistant *owner = weakSelf;
            if (![owner current:request]) return;
            if (!Accepts(Definition(entry, owner->_policy(identifier)), input) ||
                ([error.domain isEqual:NAPErrorDomain] && error.code == NAPErrorDenied))
                return [owner finish:request output:nil code:NAPAIDenied];
            [owner finish:request output:output code:error ? NAPAIExecutionFailed : 0];
        });
    }];
}
@end
