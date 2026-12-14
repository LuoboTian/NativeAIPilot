#import "NAPCore.h"

NSErrorDomain const NAPErrorDomain = @"org.nativeaipilot.core";

static NSError *NAPFailure(NAPError code, NSString *message) {
    return [NSError errorWithDomain:NAPErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@interface NAPCapability ()
@property (nonatomic, copy, readonly) NSArray<NSString *> *inputs;
@property (nonatomic, copy, readonly) NSArray<NSString *> *outputs;
@property (nonatomic, copy, readonly) NAPHandler handler;
@end

@implementation NAPCapability
- (instancetype)initWithID:(NSString *)identifier title:(NSString *)title
                 inputKeys:(NSArray<NSString *> *)inputKeys
                outputKeys:(NSArray<NSString *> *)outputKeys handler:(NAPHandler)handler {
    if ((self = [super init])) {
        _identifier = [identifier copy];
        _title = [title copy];
        _inputs = [[NSArray alloc] initWithArray:inputKeys copyItems:YES];
        _outputs = [[NSArray alloc] initWithArray:outputKeys copyItems:YES];
        _handler = [handler copy];
    }
    return self;
}
@end

static BOOL NAPValidKeys(NSArray *keys) {
    for (id key in keys) {
        if (![key isKindOfClass:NSString.class] || ![key length]) return NO;
    }
    return [NSSet setWithArray:keys].count == keys.count;
}

// Copy mutable strings as well as the dictionary before crossing an async boundary.
static NAPFields *NAPSnapshot(NAPFields *fields, NSArray<NSString *> *keys) {
    if (![fields isKindOfClass:NSDictionary.class] || fields.count != keys.count) return nil;
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        if (![fields[key] isKindOfClass:NSString.class]) return nil;
        snapshot[key] = [fields[key] copy];
    }
    return [snapshot copy];
}

@implementation NAPPilot {
    NSMutableDictionary<NSString *, NAPCapability *> *_registry;
    NAPAuthorizer _authorize;
}

- (instancetype)initWithAuthorizer:(NAPAuthorizer)authorizer {
    if ((self = [super init])) {
        _registry = [NSMutableDictionary dictionary];
        _authorize = [authorizer copy];
    }
    return self;
}

- (BOOL)registerCapabilities:(NSArray<NAPCapability *> *)capabilities error:(NSError **)error {
    @synchronized (_registry) {
        NSMutableDictionary *pending = [NSMutableDictionary dictionary];
        for (NAPCapability *action in capabilities) {
            if (!action.identifier.length || !action.title.length || !action.handler ||
                !NAPValidKeys(action.inputs) || !NAPValidKeys(action.outputs)) {
                if (error) *error = NAPFailure(NAPErrorInvalidDeclaration, @"Invalid capability");
                return NO;
            }
            if (_registry[action.identifier] || pending[action.identifier]) {
                if (error) *error = NAPFailure(NAPErrorDuplicate, @"Duplicate capability");
                return NO;
            }
            pending[action.identifier] = action;
        }
        [_registry addEntriesFromDictionary:pending];
        return YES;
    }
}

- (void)execute:(NSString *)identifier input:(NAPFields *)input completion:(NAPCompletion)completion {
    NAPCapability *action;
    @synchronized (_registry) {
        action = _registry[identifier];
    }
    if (!action) {
        completion(nil, NAPFailure(NAPErrorUnknownCapability, @"Unknown capability"));
        return;
    }
    NAPFields *snapshot = NAPSnapshot(input, action.inputs);
    if (!snapshot) {
        completion(nil, NAPFailure(NAPErrorInvalidInput, @"Invalid input fields"));
        return;
    }
    if (!_authorize || !_authorize(action.identifier)) {
        completion(nil, NAPFailure(NAPErrorDenied, @"Access denied"));
        return;
    }
    NSObject *gate = [NSObject new];
    __block BOOL finished = NO;
    NSArray *outputs = action.outputs;
    action.handler(snapshot, ^(NAPFields *output, NSError *error) {
        @synchronized (gate) {
            if (finished) return;
            finished = YES;
        }
        NAPFields *result = error ? nil : NAPSnapshot(output, outputs);
        if (!result && !error) error = NAPFailure(NAPErrorInvalidOutput, @"Invalid output fields");
        completion(result, error);
    });
}
@end
