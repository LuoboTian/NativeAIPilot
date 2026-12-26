#import <UIKit/UIKit.h>

#if DEBUG && (TARGET_OS_SIMULATOR || NAP_DEVICE_QA)
@interface NAPOCFixture : NSObject
- (void)startWithCompletion:(void (^ _Nonnull)(void))completion;
- (void)observeContainer:(UIView * _Nonnull)container
                revision:(NSString * _Nonnull (^ _Nonnull)(void))revision
              completion:(void (^ _Nonnull)(void))completion;
- (void)toggle;
@end
#endif
