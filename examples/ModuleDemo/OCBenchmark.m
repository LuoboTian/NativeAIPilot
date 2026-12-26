#if DEBUG && NAP_BENCHMARK
#import "Adapters.h"
#import <mach/mach.h>
#if NAP_DEVICE_QA
@import PilotDebug;
#endif

NAPBenchmarkMemory NAPReadBenchmarkMemory(void) {
    task_vm_info_data_t info = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t result = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    if (result != KERN_SUCCESS || count < TASK_VM_INFO_REV3_COUNT || info.ledger_phys_footprint_peak <= 0) {
        return (NAPBenchmarkMemory){0};
    }
    return (NAPBenchmarkMemory){info.phys_footprint, (uint64_t)info.ledger_phys_footprint_peak};
}

@interface OCProbe : NSObject
@property(nonatomic, readonly) NSInteger generation;
@property(nonatomic, readonly) BOOL ready;
@end

@implementation OCProbe
- (instancetype)init {
    if ((self = [super init])) {
        _generation = 1;
        _ready = YES;
    }
    return self;
}
@end

@interface OCLargeProbe : OCProbe
@property(nonatomic, readonly) NSString *payload;
@end

@implementation OCLargeProbe
- (instancetype)init {
    if ((self = [super init])) {
        _payload = [@"" stringByPaddingToLength:400 withString:@"x" startingAtIndex:0];
    }
    return self;
}
@end

@implementation OCScaleProbe {
    NSArray<OCProbe *> *_objects;
#if NAP_DEVICE_QA
    NAPPilotDebugSession *_session;
#endif
}

- (nullable instancetype)initWithCount:(NSInteger)count oversized:(BOOL)oversized {
    self = [super init];
    if (!self) return nil;
    NSMutableArray *objects = [NSMutableArray arrayWithCapacity:count];
    for (NSInteger index = 0; index < count; index++) {
        [objects addObject:oversized ? [OCLargeProbe new] : [OCProbe new]];
    }
    _objects = [objects copy];
#if NAP_DEVICE_QA
    NSMutableArray *declarations = [NSMutableArray arrayWithCapacity:count];
    NSMutableSet *ids = [NSMutableSet setWithCapacity:count];
    NSSet *fields = [NSSet setWithArray:oversized ? @[@"generation", @"ready", @"payload"]
                                                 : @[@"generation", @"ready"]];
    for (NSInteger index = 0; index < count; index++) {
        NSString *name = [NSString stringWithFormat:@"m%ld", (long)index];
        [ids addObject:name];
        [declarations addObject:[[NAPPilotModule alloc] initWithID:name version:@"1.0.0"
                                     dependencies:@[] object:_objects[index] fields:fields]];
    }
    NAPPilotModules *catalog = [[NAPPilotModules alloc] initWithModules:declarations allowing:ids error:NULL];
    if (!catalog) return nil;
    NSSet *allowed = [NSSet setWithArray:@[@"capabilities.list", @"modules.list", @"runtime.inspect",
                                          @"runtime.read", @"state.read", @"state.snapshot", @"state.diff"]];
    _session = [[NAPPilotDebugSession alloc] initWithModules:catalog
        authorize:^BOOL(NSString *method) { return [allowed containsObject:method]; }];
#endif
    return self;
}

#if NAP_DEVICE_QA
- (void)startWithCompletion:(void (^)(void))completion {
    [_session startWithCompletion:completion];
}
#endif
@end
#endif
