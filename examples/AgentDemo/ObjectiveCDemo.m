#import "ObjectiveCDemo.h"

#if DEBUG && (TARGET_OS_SIMULATOR || NAP_DEVICE_QA)
@import PilotDebug;

@interface NAPOCBase : NSObject
@property(nonatomic, readonly) NSString *source;
@end
@implementation NAPOCBase
- (NSString *)source { return @"objective-c"; }
@end

@interface NAPOCCart : NAPOCBase
@property(nonatomic) NSInteger quantity;
@property(nonatomic, readonly) BOOL added;
@property(nonatomic, readonly) NSString *note;
@property(nonatomic, readonly) NSNumber *total;
@property(nonatomic, readonly) NSString *accessToken;
@end
@implementation NAPOCCart
- (NSInteger)getQuantity { return -1; } // KVC would choose this method.
- (BOOL)added { return self.quantity > 0; }
- (NSString *)note { return self.added ? @"Added" : nil; }
- (NSNumber *)total { return @(self.quantity * 5); }
- (NSString *)accessToken { return @"filtered"; }
@end

@interface NAPOCFault : NSObject
@property(nonatomic, readonly) NSString *broken;
@end
@implementation NAPOCFault
- (NSString *)broken {
    [NSException raise:NSInternalInconsistencyException format:@"Synthetic failure"];
    return nil;
}
@end

@implementation NAPOCFixture {
    NAPOCCart *_cart;
    NAPOCFault *_fault;
    NAPPilotDebugSession *_session;
    NSUInteger _revision;
}

- (void)startWithCompletion:(void (^ _Nonnull)(void))completion {
    _cart = [NAPOCCart new];
    NSString *mode = NSProcessInfo.processInfo.environment[@"NAP_OBJC"];
    if ([mode isEqualToString:@"observe"]) {
        _session = [[NAPPilotDebugSession alloc] initObservingObject:_cart named:@"cart"];
    } else if ([mode isEqualToString:@"edge"]) {
        _fault = [NAPOCFault new];
        NAPPilotRuntimeObject *expired;
        @autoreleasepool {
            NAPOCCart *temporary = [NAPOCCart new];
            expired = [[NAPPilotRuntimeObject alloc] initWithObject:temporary allowedPaths:nil];
        }
        NSDictionary *roots = @{
            @"fault": [[NAPPilotRuntimeObject alloc] initWithObject:_fault allowedPaths:nil],
            @"expired": expired
        };
        _session = [[NAPPilotDebugSession alloc] initObserving:roots authorize:^BOOL(NSString *method) {
            return ![method isEqualToString:@"state.read"];
        }];
    } else {
        __weak NAPOCCart *cart = _cart;
        __weak NAPOCFixture *owner = self;
        NSDictionary *roots = @{
            @"cart": [[NAPPilotRuntimeObject alloc] initWithObject:_cart
                allowedPaths:[NSSet setWithArray:@[@"quantity", @"added", @"note", @"accessToken"]]],
            @"details": [[NAPPilotRuntimeObject alloc] initWithAllowedPaths:nil provider:^NSObject *{
                NAPOCCart *live = cart;
                if (!live) return nil;
                return @{@"items": @[@{@"quantity": @(live.quantity)}],
                         @"local": @YES, @"access_token": @NO, @"optional": NSNull.null};
            }]
        };
        _session = [[NAPPilotDebugSession alloc] initWithObjects:roots
            authorize:^BOOL(NSString *method) { return YES; }
            allowedControls:[NSSet setWithObject:@"native.edit"]
            revision:^NSString *{
                NAPOCFixture *live = owner;
                return live ? @(live->_revision).stringValue : @"";
            }];
    }
    [_session startWithCompletion:completion];
}

- (void)observeContainer:(UIView *)container revision:(NSString *(^)(void))revision
              completion:(void (^)(void))completion {
    __weak UIWindow *approved = container.window;
    NAPPilotSurface *surface = [[NAPPilotSurface alloc]
        initWithContainer:container masked:[NSSet setWithObject:@"private"]
        inputs:[NSSet setWithArray:@[@"query", @"secure"]] back:@"back"
        allowCapture:^BOOL(UIWindow *window) { return window == approved; }];
    _session = [[NAPPilotDebugSession alloc] initWithSurface:surface
        authorize:^BOOL(NSString *method) { return [method hasPrefix:@"ui."] || [method isEqual:@"agent.run"] || [method isEqual:@"capabilities.list"]; }
        revision:revision];
    [_session startWithCompletion:completion];
}

- (void)toggle {
    _cart.quantity = _cart.added ? 0 : 1;
    _revision++;
}
@end
#endif
