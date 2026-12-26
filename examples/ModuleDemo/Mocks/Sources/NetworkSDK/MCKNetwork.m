#import "NetworkSDK.h"

@implementation MCKNetwork

- (instancetype)init {
    self = [super init];
    if (self) {
        _generation = 1;
        _requests = 1;
    }
    return self;
}

- (void)selectGeneration:(NSInteger)generation {
    _generation = generation;
}

- (NSInteger)fetch {
    _requests += 1;
    return _generation;
}

- (void)reset {
    _generation = 1;
    _requests = 1;
}

@end
