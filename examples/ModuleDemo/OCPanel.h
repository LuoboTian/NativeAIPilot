#if DEBUG && NAP_DEVICE_QA
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface OCPanel : UIViewController
- (nullable instancetype)initWithModules:(NSArray<NSObject *> *)declarations
                         action:(void (^)(NSString *identifier))action
                         status:(NSString *(^)(void))status NS_SWIFT_NAME(init(modules:action:status:));
- (void)recordModule:(NSString *)module event:(NSString *)event correlation:(NSUUID *)correlation
    NS_SWIFT_NAME(record(module:event:correlation:));
@end

NS_ASSUME_NONNULL_END
#endif
