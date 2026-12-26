#import "StudioOC.h"

static NSString *const HoursID = @"studio.hours";

NSArray<NSDictionary *> *StudioTools(void) {
    return @[@{
        @"version": @1, @"effect": @"read", @"capabilityID": HoursID,
        @"definition": @{
            @"name": @"studio_hours", @"description": @"查询工作室营业时间",
            @"inputSchema": @{
                @"type": @"object", @"required": @[@"day"], @"additionalProperties": @NO,
                @"properties": @{@"day": @{@"type": @"string"}}
            }
        }
    }];
}

@interface StudioOCProvider : NSObject <NAPModelProvider>
@end

@implementation StudioOCProvider
- (dispatch_block_t)proposeForText:(NSString *)text tools:(NSArray<NSDictionary *> *)tools
                            reply:(NAPModelReply)reply {
    NSString *tool = tools.firstObject[@"name"];
    if (![tool isEqual:@"studio_hours"]) {
        reply(@{@"kind": @"unsupported"});
    } else if ([text isEqual:@"工作室几点开门"]) {
        reply(@{@"kind": @"clarify", @"tool": tool, @"missing": @[@"day"]});
    } else {
        NSString *day = @{@"今天几点开门": @"today", @"明天几点开门": @"tomorrow",
                          @"模拟异常": @"other", @"模拟服务失败": @"today"}[text];
        if (day) {
            reply(@{@"kind": @"call", @"tool": tool, @"arguments": @{@"day": day}});
        } else {
            reply(@{@"kind": @"unsupported"});
        }
    }
    return nil;
}
@end

static NAPPilot *HoursPilot(NAPAuthorizer allowed, dispatch_block_t didRead,
                            BOOL (^simulateFailure)(void), NSError **error) {
    NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:allowed];
    NAPCapability *hours = [[NAPCapability alloc] initWithID:HoursID title:@"工作室营业时间"
        inputKeys:@[@"day"] outputKeys:@[@"hours"] handler:^(NAPFields *input, NAPCompletion finish) {
            NSString *result = @{@"today": @"10:00–18:00", @"tomorrow": @"10:00–20:00"}[input[@"day"]];
            if (!result) {
                finish(nil, [NSError errorWithDomain:NAPErrorDomain code:NAPErrorInvalidInput userInfo:nil]);
                return;
            }
            BOOL fail = simulateFailure();
            didRead();
            if (fail) {
                finish(nil, [NSError errorWithDomain:@"studio.demo" code:1 userInfo:nil]);
                return;
            }
            finish(@{@"hours": result}, nil);
        }];
    return [pilot registerCapabilities:@[hours] error:error] ? pilot : nil;
}

@implementation StudioOC
- (instancetype)initWithAuthorize:(BOOL (^)(void))authorize didRead:(dispatch_block_t)didRead
                             error:(NSError **)error {
    if (!(self = [super init])) return nil;
    NAPAuthorizer allowed = ^BOOL(NSString *identifier) {
        return [identifier isEqual:HoursID] && authorize();
    };
    _shortcut = HoursPilot(allowed, didRead, ^BOOL{ return NO; }, error);
    if (!_shortcut) return nil;
    // The main-thread assistant revalidates the exact query just before execution.
    // This local fault flag is never an argument supplied by the provider or shortcut.
    __block BOOL fail = NO;
    NAPPilot *ai = HoursPilot(allowed, didRead, ^BOOL{ return fail; }, error);
    if (!ai) return nil;
    _assistant = [[NAPAssistant alloc] initWithPilot:ai tools:StudioTools()
        policy:^NSDictionary *(NSString *identifier) {
            return allowed(identifier) ? @{@"day": @[@"today", @"tomorrow"]} : nil;
        } validate:^BOOL(NSString *text, NSString *identifier, NAPFields *input) {
            if (![identifier isEqual:HoursID]) return NO;
            fail = [text isEqual:@"模拟服务失败"];
            NSString *day = input[@"day"];
            if ([day isEqual:@"today"]) return [text isEqual:@"今天几点开门"] || fail;
            return [day isEqual:@"tomorrow"] && [text isEqual:@"明天几点开门"];
        } provider:[StudioOCProvider new]];
    return self;
}
@end
