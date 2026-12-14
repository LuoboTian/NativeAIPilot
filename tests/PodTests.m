#import "EchoService.h"
#import "NAPBindings.h"

int main(void) {
    @autoreleasepool {
        EchoService *service = [EchoService new];
        NAPAuthorizer allow = ^BOOL(NSString *identifier) { return YES; };
        NAPPilot *app = [[NAPPilot alloc] initWithAuthorizer:allow];
        NAPPilot *ai = [[NAPPilot alloc] initWithAuthorizer:allow];
        NSCAssert(NAPInstallEchoService(app, service, @"app", NULL), @"App registration failed");
        NSCAssert(NAPInstallEchoService(ai, service, @"ai", NULL), @"AI registration failed");
        NSCAssert(!NAPInstallEchoService(app, service, @"remote", NULL), @"Unexpected source");
        NSArray *tools = NAPGeneratedAITools();
        NSCAssert(tools.count == 1 && [tools.firstObject[@"capabilityID"] isEqual:@"demo.echo"],
                  @"Wrong tool catalog");
        __block int replies = 0;
        [app execute:@"demo.status" input:@{} completion:^(NAPFields *output, NSError *error) {
            NSCAssert(!error && [output[@"status"] isEqual:@"Ready"], @"Missing app-only action");
            replies++;
        }];
        [ai execute:@"demo.status" input:@{} completion:^(NAPFields *output, NSError *error) {
            NSCAssert(!output && error.code == NAPErrorUnknownCapability, @"App-only action leaked");
            replies++;
        }];
        [ai execute:@"demo.echo" input:@{@"text": @"test"} completion:^(NAPFields *output, NSError *error) {
            NSCAssert(!error && [output[@"text"] isEqual:@"test"], @"Unexpected echo");
            replies++;
        }];
        NSCAssert(replies == 3, @"Incomplete dispatch");
        puts("Objective-C generated registry and catalog passed");
    }
    return 0;
}
