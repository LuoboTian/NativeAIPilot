#import "EchoService.h"

@implementation EchoService
- (void)nap_echo:(NAPFields *)input completion:(NAPCompletion)finish {
    finish(input, nil);
}

- (void)nap_status:(NAPFields *)input completion:(NAPCompletion)finish {
    finish(@{@"status": @"Ready"}, nil);
}
@end
