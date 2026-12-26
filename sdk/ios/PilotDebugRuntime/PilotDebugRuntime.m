#import "PilotDebugRuntime.h"

#if DEBUG && (TARGET_OS_SIMULATOR || NAP_DEVICE_QA) && TARGET_OS_IOS
#import <objc/runtime.h>

// Never interpret remote input as a key path. The caller passes a name from the
// host's allowlist. Require a declared property and a conventional getter.
NSString *NAPDebugPropertyType(NSObject *object, NSString *name) {
    if (!name.length || [name containsString:@"."]) return nil;
    objc_property_t property = class_getProperty(object_getClass(object), name.UTF8String);
    if (!property || ![name isEqualToString:@(property_getName(property))]) return nil;
    char *custom = property_copyAttributeValue(property, "G");
    if (custom) {
        free(custom);
        return nil;
    }
    Method getter = class_getInstanceMethod(object_getClass(object), NSSelectorFromString(name));
    if (!getter || method_getNumberOfArguments(getter) != 2) return nil;
    char *raw = property_copyAttributeValue(property, "T");
    if (!raw) return nil;
    NSString *type = @(raw);
    free(raw);
    char result[16] = {0};
    method_getReturnType(getter, result, sizeof(result));
    if (result[0] != type.UTF8String[0]) return nil;
    if ([type isEqualToString:@"@\"NSString\""]) return @"string";
    if ([type isEqualToString:@"@\"NSNumber\""]) return @"number";
    if ([type isEqualToString:@"B"]) return @"boolean";
    if (type.length == 1 && [@"cCsSiIlLqQfd" containsString:type]) return @"number";
    return nil;
}

id NAPDebugPropertyValue(NSObject *object, NSString *name) {
    @try {
        NSString *type = NAPDebugPropertyType(object, name);
        if (!type) return nil;
        // KVC may prefer getFoo to foo, or consult an overridden valueForKey:.
        // Dispatch only the exact property getter verified above.
        SEL selector = NSSelectorFromString(name);
        Method getter = class_getInstanceMethod(object_getClass(object), selector);
        NSMethodSignature *signature = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(getter)];
        NSInvocation *call = [NSInvocation invocationWithMethodSignature:signature];
        call.selector = selector;
        [call invokeWithTarget:object];
#define NAP_BOX(code, T) case code: { T v; [call getReturnValue:&v]; return @(v); }
        switch (signature.methodReturnType[0]) {
            NAP_BOX('B', bool)
            NAP_BOX('c', signed char)
            NAP_BOX('C', unsigned char)
            NAP_BOX('s', short)
            NAP_BOX('S', unsigned short)
            NAP_BOX('i', int)
            NAP_BOX('I', unsigned int)
            NAP_BOX('l', long)
            NAP_BOX('L', unsigned long)
            NAP_BOX('q', long long)
            NAP_BOX('Q', unsigned long long)
            NAP_BOX('f', float)
            NAP_BOX('d', double)
            case '@': break;
            default: return nil;
        }
#undef NAP_BOX
        __unsafe_unretained id value = nil;
        [call getReturnValue:&value];
        if (!value) return NSNull.null;
        Class expected = [type isEqualToString:@"string"] ? NSString.class : NSNumber.class;
        return [value isKindOfClass:expected] ? [value copy] : nil;
    } @catch (NSException *exception) {
        // An unavailable getter must not expose exception details to the agent.
        return nil;
    }
}
#endif
