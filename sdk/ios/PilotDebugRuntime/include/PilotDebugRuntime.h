#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

#if TARGET_OS_IOS
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString * _Nullable NAPDebugPropertyType(NSObject *object, NSString *name);
FOUNDATION_EXPORT id _Nullable NAPDebugPropertyValue(NSObject *object, NSString *name);
NS_ASSUME_NONNULL_END
#endif
