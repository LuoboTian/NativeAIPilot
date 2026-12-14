#import "PilotChat.h"

static NSString *const Clarify = @"nap_request_details";
static const NSUInteger ResponseLimit = 256 * 1024;

static NSDictionary *Object(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static id Only(id array) {
    return [array isKindOfClass:NSArray.class] && [array count] == 1 ? [array firstObject] : nil;
}

static NSUInteger MemberCount(id value) {
    NSUInteger total = 0;
    if (Object(value)) {
        total = [value count];
        for (id key in value) total += MemberCount(value[key]);
    } else if ([value isKindOfClass:NSArray.class]) {
        for (id item in value) total += MemberCount(item);
    }
    return total;
}

// Foundation collapses duplicate keys. Each unquoted colon must correspond
// to one surviving member, including keys written with Unicode escapes.
static NSDictionary *Decode(NSData *data) {
    if (!data.length || data.length > ResponseLimit) return nil;
    const uint8_t *bytes = data.bytes;
    BOOL quoted = NO;
    uint8_t previous = 0;
    NSUInteger members = 0, depth = 0;
    for (NSUInteger i = 0; i < data.length; i++) {
        uint8_t c = bytes[i];
        if (!c) return nil;
        if (quoted && c == '\\') { i++; continue; }
        if (c == '"') { quoted = !quoted; previous = c; continue; }
        if (quoted || c == ' ' || c == '\r' || c == '\n' || c == '\t') continue;
        if (previous == ',' && (c == '}' || c == ']')) return nil;
        previous = c;
        if (c == ':') members++;
        if ((c == '{' || c == '[') && ++depth > 32) return nil;
        if (c == '}' || c == ']') {
            if (!depth) return nil;
            depth--;
        }
    }
    if (quoted || depth) return nil;
    NSDictionary *result = Object([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]);
    return result && MemberCount(result) == members ? result : nil;
}

// An empty object is an invalid provider response. nil is reserved for transport failure.
static NSDictionary *Normalize(NSData *data, NAPChatFormat format) {
    NSDictionary *root = Decode(data);
    if (!root || root[@"error"]) return @{};
    NSString *name;
    NSDictionary *args;
    if (format == NAPChatCompletions) {
        NSDictionary *choice = Object(Only(root[@"choices"]));
        NSDictionary *message = Object(choice[@"message"]);
        if (![message[@"role"] isEqual:@"assistant"] ||
            (message[@"function_call"] && message[@"function_call"] != NSNull.null) ||
            (message[@"server_tool_calls"] && message[@"server_tool_calls"] != NSNull.null &&
             ![message[@"server_tool_calls"] isEqual:@[]]) ||
            (message[@"refusal"] && message[@"refusal"] != NSNull.null)) return @{};
        if ([choice[@"finish_reason"] isEqual:@"stop"] && !message[@"tool_calls"])
            return @{@"kind": @"unsupported"};
        NSDictionary *call = Object(Only(message[@"tool_calls"]));
        if (![choice[@"finish_reason"] isEqual:@"tool_calls"] || ![call[@"type"] isEqual:@"function"])
            return @{};
        NSDictionary *function = Object(call[@"function"]);
        NSString *json = function[@"arguments"];
        if (![json isKindOfClass:NSString.class]) return @{};
        args = Decode([json dataUsingEncoding:NSUTF8StringEncoding]);
        name = function[@"name"];
    } else {
        if (![root[@"role"] isEqual:@"assistant"] || ![root[@"content"] isKindOfClass:NSArray.class])
            return @{};
        NSDictionary *call = nil;
        for (id item in root[@"content"]) {
            NSDictionary *part = Object(item);
            if ([part[@"type"] isEqual:@"text"]) continue;
            if (call || ![part[@"type"] isEqual:@"tool_use"]) return @{};
            call = part;
        }
        if (!call && [root[@"stop_reason"] isEqual:@"end_turn"]) return @{@"kind": @"unsupported"};
        if (!call || ![root[@"stop_reason"] isEqual:@"tool_use"]) return @{};
        name = call[@"name"];
        args = Object(call[@"input"]);
    }
    if (![name isKindOfClass:NSString.class] || !name.length || !args) return @{};
    if ([name isEqual:Clarify]) {
        if (args.count != 2 || !args[@"tool"] || !args[@"missing"]) return @{};
        return @{@"kind": @"clarify", @"tool": args[@"tool"], @"missing": args[@"missing"]};
    }
    return @{@"kind": @"call", @"tool": name, @"arguments": args};
}

static NSDictionary *Body(NSString *model, NAPChatFormat format, NSString *text, NSArray *definitions) {
    NSMutableArray *tools = [NSMutableArray array];
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *tool in definitions) {
        NSString *name = tool[@"name"];
        if ([name isEqual:Clarify] || !name.length || [names containsObject:name]) return nil;
        [names addObject:name];
    }
    if (!names.count) return nil;
    NSDictionary *clarify = @{
        @"name": Clarify, @"description": @"Request required fields missing from the user's message.",
        @"inputSchema": @{@"type": @"object", @"additionalProperties": @NO,
            @"properties": @{@"tool": @{@"type": @"string", @"enum": names},
                             @"missing": @{@"type": @"array", @"items": @{@"type": @"string"}}},
            @"required": @[@"tool", @"missing"]}};
    for (NSDictionary *tool in [definitions arrayByAddingObject:clarify]) {
        if (format == NAPChatCompletions) {
            [tools addObject:@{@"type": @"function", @"function": @{
                @"name": tool[@"name"], @"description": tool[@"description"],
                @"parameters": tool[@"inputSchema"]}}];
        } else {
            [tools addObject:@{@"name": tool[@"name"], @"description": tool[@"description"],
                               @"input_schema": tool[@"inputSchema"]}];
        }
    }
    NSString *instruction = @"Propose at most one listed tool for an explicit request. Never invent values, "
        @"even when an enum has a single option. Use nap_request_details for missing required fields. "
        @"For negation, unsupported actions or conflicting requests, reply without tool calls.";
    NSDictionary *user = @{@"role": @"user", @"content": text};
    if (format == NAPClaudeMessages)
        return @{@"model": model, @"system": instruction, @"messages": @[user], @"tools": tools,
                 @"max_tokens": @1024, @"stream": @NO};
    return @{@"model": model, @"tools": tools, @"stream": @NO,
             @"messages": @[@{@"role": @"system", @"content": instruction}, user]};
}

// A session per proposal keeps its delegate, cancellation and response buffer isolated.
@interface NAPChatExchange : NSObject <NSURLSessionDataDelegate>
@property (nonatomic) NAPChatFormat format;
@property (nonatomic, copy) NAPModelReply reply;
@property (nonatomic, strong) NSMutableData *buffer;
@end

@implementation NAPChatExchange
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    BOOL ok = [response isKindOfClass:NSHTTPURLResponse.class] &&
        [(NSHTTPURLResponse *)response statusCode] == 200 &&
        response.expectedContentLength <= (int64_t)ResponseLimit;
    if (ok) self.buffer = [NSMutableData data];
    completionHandler(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (data.length > ResponseLimit - self.buffer.length) {
        self.buffer = nil;
        [task cancel];
    } else {
        [self.buffer appendData:data];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    [session finishTasksAndInvalidate];
    self.reply(error || !self.buffer ? nil : Normalize(self.buffer, self.format));
    self.reply = nil;
}
@end

@implementation NAPChatProvider {
    NSURL *_endpoint;
    NSString *_model;
    NAPChatFormat _format;
    NAPChatCredential _credential;
}

- (instancetype)initWithEndpoint:(NSURL *)endpoint model:(NSString *)model
                          format:(NAPChatFormat)format credential:(NAPChatCredential)credential {
    if (![endpoint.scheme.lowercaseString isEqual:@"https"] || !endpoint.host.length ||
        endpoint.user || endpoint.password || endpoint.fragment || endpoint.query ||
        ![model stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ||
        !credential || (format != NAPChatCompletions && format != NAPClaudeMessages)) return nil;
    if ((self = [super init])) {
        _endpoint = [endpoint copy];
        _model = [model copy];
        _format = format;
        _credential = [credential copy];
    }
    return self;
}

- (NSURLSessionConfiguration *)configuration {
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    config.URLCache = nil;
    config.timeoutIntervalForRequest = 30;
    config.timeoutIntervalForResource = 60;
    return config;
}

- (dispatch_block_t)proposeForText:(NSString *)text tools:(NSArray<NSDictionary *> *)tools
                            reply:(NAPModelReply)reply {
    NSDictionary *body = Body(_model, _format, text, tools);
    NSString *token = _credential();
    if (!body || !token.length || [token rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
        reply(nil);
        return nil;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:_endpoint];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
    if (!request.HTTPBody) { reply(nil); return nil; }
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    if (_format == NAPClaudeMessages) {
        [request setValue:token forHTTPHeaderField:@"x-api-key"];
        [request setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];
    } else {
        [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    }
    NAPChatExchange *exchange = [NAPChatExchange new];
    exchange.format = _format;
    exchange.reply = reply;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:self.configuration delegate:exchange delegateQueue:nil];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request];
    [task resume];
    return ^{ [session invalidateAndCancel]; };
}
@end
