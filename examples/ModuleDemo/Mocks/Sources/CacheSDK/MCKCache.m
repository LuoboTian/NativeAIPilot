#import "CacheSDK.h"

@implementation MCKCache

- (instancetype)init {
    self = [super init];
    if (self) {
        _generation = 1;
    }
    return self;
}

- (void)storeGeneration:(NSInteger)generation {
    _generation = generation;
}

- (NSInteger)reuse {
    _hits += 1;
    return _generation;
}

- (void)reset {
    _generation = 1;
    _hits = 0;
}

@end
