#import <UIKit/UIKit.h>
#import "ShipmentService.h"

static UILabel *Label(NSString *text, UIFontTextStyle style, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.textColor = color;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    return label;
}

static UIStackView *Stack(NSArray<UIView *> *views, BOOL card) {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    if (card) {
        stack.layoutMarginsRelativeArrangement = YES;
        stack.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(20, 20, 20, 20);
        stack.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        stack.layer.cornerRadius = 20;
    }
    return stack;
}

@interface DemoController : UIViewController
- (BOOL)isSignedIn;
@end

@implementation DemoController {
    NAPPilot *_pilot;
    ShipmentService *_orders;
    UISwitch *_signedIn;
    UISegmentedControl *_status;
    UILabel *_result;
    UILabel *_count;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.view.tintColor = UIColor.systemIndigoColor;
    _orders = ShipmentService.shared;
    _signedIn = [UISwitch new];
    _signedIn.on = ShipmentService.demoSignedIn;
    _signedIn.onTintColor = self.view.tintColor;
    _signedIn.accessibilityIdentifier = @"signedIn";
    [_signedIn addTarget:self action:@selector(resetResult) forControlEvents:UIControlEventValueChanged];
    __weak typeof(self) weakSelf = self;
    _pilot = [[NAPPilot alloc] initWithAuthorizer:^BOOL(NSString *identifier) {
        return [identifier isEqual:@"shipment.lookup"] && weakSelf.isSignedIn;
    }];
    NSError *error = nil;
    if (!NAPInstallGenerated(_pilot, _orders, &error)) {
        self.view = Label(error.localizedDescription, UIFontTextStyleBody, UIColor.systemRedColor);
        return;
    }

    UIStackView *login = [[UIStackView alloc] initWithArrangedSubviews:@[
        Label(@"模拟登录", UIFontTextStyleBody, UIColor.labelColor), _signedIn]];
    login.alignment = UIStackViewAlignmentCenter;
    _status = [[UISegmentedControl alloc] initWithItems:@[@"运输中", @"已签收"]];
    _status.selectedSegmentIndex = 0;
    [_status addTarget:self action:@selector(resetResult) forControlEvents:UIControlEventValueChanged];
    UIStackView *controls = Stack(@[login,
        Label(@"测试订单状态", UIFontTextStyleSubheadline, UIColor.secondaryLabelColor), _status], YES);

    UIButtonConfiguration *config = UIButtonConfiguration.filledButtonConfiguration;
    config.title = @"查询物流";
    config.image = [UIImage systemImageNamed:@"shippingbox"];
    config.imagePadding = 8;
    config.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    config.buttonSize = UIButtonConfigurationSizeLarge;
    UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    button.accessibilityIdentifier = @"lookup";
    [button addTarget:self action:@selector(lookup) forControlEvents:UIControlEventTouchUpInside];
    _result = Label(@"", UIFontTextStyleTitle2, UIColor.labelColor);
    _result.accessibilityIdentifier = @"result";
    _count = Label(@"", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    _count.accessibilityIdentifier = @"count";
    [self resetResult];
    UIStackView *receipt = Stack(@[
        Label(@"执行结果", UIFontTextStyleHeadline, UIColor.labelColor), _result, _count], YES);
    UIStackView *content = Stack(@[
        Label(@"NativeAIPilot   /   OC Demo", UIFontTextStyleHeadline, self.view.tintColor),
        Label(@"物流查询", UIFontTextStyleLargeTitle, UIColor.labelColor),
        Label(@"上个月购买的耳机  ·  本地模拟订单", UIFontTextStyleBody, UIColor.secondaryLabelColor),
        controls, button, receipt,
        Label(@"关闭模拟登录后再次查询，检查业务调用次数是否保持不变。", UIFontTextStyleFootnote, UIColor.secondaryLabelColor)
    ], NO);
    content.spacing = 20;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    [scroll addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-48],
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:32],
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:24],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-24]
    ]];
}

- (BOOL)isSignedIn { return _signedIn.isOn; }

- (void)resetResult {
    ShipmentService.demoSignedIn = _signedIn.isOn;
    _result.text = @"等待查询";
    _result.textColor = UIColor.secondaryLabelColor;
    [self updateCount];
}

- (void)updateCount {
    _count.text = [NSString stringWithFormat:@"shipment.lookup  ·  业务调用 %lu 次", (unsigned long)_orders.lookupCount];
}

- (void)lookup {
    _orders.status = [_status titleForSegmentAtIndex:_status.selectedSegmentIndex];
    [_pilot execute:@"shipment.lookup" input:@{@"keyword": @"耳机", @"period": @"lastMonth"}
         completion:^(NAPFields *output, NSError *error) {
        self->_result.text = error.code == NAPErrorDenied ? @"请先登录" : (error.localizedDescription ?: output[@"status"]);
        self->_result.textColor = error ? UIColor.systemRedColor : UIColor.systemIndigoColor;
        [self updateCount];
    }];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    if ([NSProcessInfo.processInfo.arguments containsObject:@"-ResetDemoLogin"]) ShipmentService.demoSignedIn = YES;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [DemoController new];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
