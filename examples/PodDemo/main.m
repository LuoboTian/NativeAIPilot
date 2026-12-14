@import UIKit;
#import "EchoService.h"
#import "NAPBindings.h"

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *screen = [UIViewController new];
    screen.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.window.rootViewController = screen;
    [self.window makeKeyAndVisible];

    UILabel *result = [UILabel new];
    result.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    result.textAlignment = NSTextAlignmentCenter;
    result.numberOfLines = 0;
    result.translatesAutoresizingMaskIntoConstraints = NO;
    [screen.view addSubview:result];
    [NSLayoutConstraint activateConstraints:@[
        [result.centerYAnchor constraintEqualToAnchor:screen.view.centerYAnchor],
        [result.leadingAnchor constraintEqualToAnchor:screen.view.safeAreaLayoutGuide.leadingAnchor constant:20],
        [result.trailingAnchor constraintEqualToAnchor:screen.view.safeAreaLayoutGuide.trailingAnchor constant:-20]
    ]];

    NAPPilot *pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
        return [identifier isEqual:@"demo.echo"];
    }];
    NSError *error = nil;
    if (!NAPInstallEchoService(pilot, [EchoService new], @"app", &error)) {
        result.text = error.localizedDescription;
        return YES;
    }
    [pilot execute:@"demo.echo" input:@{@"text": @"Hello from CocoaPods"} completion:^(NAPFields *data, NSError *failure) {
        result.text = failure.localizedDescription ?: [NSString stringWithFormat:@"%@\n%lu AI tool",
            data[@"text"], (unsigned long)NAPGeneratedAITools().count];
    }];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
