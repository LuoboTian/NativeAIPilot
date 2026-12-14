@import UIKit;
@import NAPCore;

@interface EchoController : UIViewController
@end

@implementation EchoController {
    NAPPilot *_pilot;
    UITextField *_input;
    UILabel *_result;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"NativeAIPilot";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    _input = [UITextField new];
    _input.text = @"Hello from Objective-C";
    _input.borderStyle = UITextBorderStyleRoundedRect;
    UIButton *button = [UIButton buttonWithConfiguration:UIButtonConfiguration.filledButtonConfiguration
                                          primaryAction:nil];
    [button setTitle:@"Run demo.echo" forState:UIControlStateNormal];
    [button addTarget:self action:@selector(run) forControlEvents:UIControlEventTouchUpInside];
    _result = [UILabel new];
    _result.numberOfLines = 0;
    _result.text = @"Waiting for input";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_input, button, _result]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 18;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:24],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24]
    ]];

    _pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
        return [identifier isEqual:@"demo.echo"];
    }];
    NAPCapability *echo = [[NAPCapability alloc] initWithID:@"demo.echo" title:@"Echo"
        inputKeys:@[@"text"] outputKeys:@[@"text"]
        handler:^(NAPFields *input, NAPCompletion finish) { finish(input, nil); }];
    NSError *error = nil;
    if (![_pilot registerCapabilities:@[echo] error:&error]) {
        button.enabled = NO;
        _result.text = error.localizedDescription;
    }
}

- (void)run {
    [_input resignFirstResponder];
    [_pilot execute:@"demo.echo" input:@{@"text": _input.text ?: @""}
         completion:^(NAPFields *output, NSError *error) {
        self->_result.text = error.localizedDescription ?: output[@"text"];
    }];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[EchoController new]];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
