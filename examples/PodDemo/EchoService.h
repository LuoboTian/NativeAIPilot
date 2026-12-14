#import <NativeAIPilot/NAPCore.h>

@interface EchoService : NSObject
- (void)nap_echo:(NAPFields *)input completion:(NAPCompletion)finish
    NAP_CAPABILITY("demo.echo", "Echo a message", "text", "text", "app,ai");

- (void)nap_status:(NAPFields *)input completion:(NAPCompletion)finish
    NAP_CAPABILITY("demo.status", "Local status", "", "status", "app");
@end
