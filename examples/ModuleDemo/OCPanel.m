#import "OCPanel.h"

#if DEBUG && NAP_DEVICE_QA
@import PilotDebug;

@implementation OCPanel {
    NAPPilotDebugSession *_session;
    void (^_action)(NSString *);
    NSString *(^_status)(void);
    NSUInteger _revision;
    BOOL _changedIdleTimer;
    UILabel *_summary;
    UILabel *_hint;
    UIButton *_repair;
}

- (nullable instancetype)initWithModules:(NSArray<NSObject *> *)declarations
                         action:(void (^)(NSString *))action
                         status:(NSString *(^)(void))status {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        // Swift-generated types cannot be forward-declared in the app bridging header.
        for (NSObject *item in declarations) {
            if (![item isKindOfClass:NAPPilotModule.class]) return nil;
        }
        NSSet *allowed = [NSSet setWithArray:@[@"account", @"network", @"cache", @"feed", @"player"]];
        NSError *failure;
        NAPPilotModules *modules = [[NAPPilotModules alloc] initWithModules:(NSArray *)declarations
            allowing:allowed error:&failure];
        if (!modules) return nil;
        _action = [action copy];
        _status = [status copy];
        NSSet *methods = [NSSet setWithArray:@[
            @"capabilities.list", @"modules.list", @"modules.trace", @"runtime.inspect", @"runtime.read",
            @"state.read", @"state.snapshot", @"state.diff", @"ui.tree", @"ui.wait",
            @"ui.click", @"ui.batch", @"agent.run"
        ]];
        NSSet *controls = [NSSet setWithArray:@[
            @"status", @"switchAccount", @"simulateStaleCache", @"simulateStalePlayer", @"repair", @"reset"
        ]];
        __weak OCPanel *owner = self;
        _session = [[NAPPilotDebugSession alloc] initWithModules:modules
            authorize:^BOOL(NSString *method) { return [methods containsObject:method]; }
            allowedControls:controls revision:^NSString *{
                OCPanel *panel = owner;
                return panel ? @(panel->_revision).stringValue : @"";
            }];
    }
    return self;
}

- (void)recordModule:(NSString *)module event:(NSString *)event correlation:(NSUUID *)correlation {
    NAPPilotModuleEvent kind;
    if ([event isEqualToString:@"updated"]) kind = NAPPilotModuleEventUpdated;
    else if ([event isEqualToString:@"reused"]) kind = NAPPilotModuleEventReused;
    else if ([event isEqualToString:@"skipped"]) kind = NAPPilotModuleEventSkipped;
    else return;
    [_session recordModule:module event:kind correlation:correlation];
}

- (UILabel *)label:(NSString *)text style:(UIFontTextStyle)style {
    UILabel *label = [UILabel new];
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.text = text;
    return label;
}

- (UIButton *)button:(NSString *)name identifier:(NSString *)identifier {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.accessibilityIdentifier = identifier;
    [button setTitle:name forState:UIControlStateNormal];
    [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    [button setTitleColor:UIColor.tertiaryLabelColor forState:UIControlStateDisabled];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.layer.cornerRadius = 14;
    button.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:50].active = YES;
    [button addTarget:self action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];

    UILabel *title = [self label:@"微光短片" style:UIFontTextStyleLargeTitle];
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    UILabel *subtitle = [self label:@"Objective-C · UIKit    /    5 个模拟 SDK" style:UIFontTextStyleSubheadline];
    subtitle.textColor = UIColor.secondaryLabelColor;
    _summary = [self label:@"" style:UIFontTextStyleTitle2];
    _summary.accessibilityIdentifier = @"status";
    _hint = [self label:@"" style:UIFontTextStyleBody];
    UILabel *chain = [self label:@"账号 → 网络 → 缓存 → 推荐 → 播放器" style:UIFontTextStyleFootnote];
    chain.textColor = UIColor.secondaryLabelColor;
    UIStackView *card = [[UIStackView alloc] initWithArrangedSubviews:@[_summary, _hint, chain]];
    card.axis = UILayoutConstraintAxisVertical;
    card.spacing = 10;
    card.layoutMargins = UIEdgeInsetsMake(18, 16, 18, 16);
    card.layoutMarginsRelativeArrangement = YES;
    card.layer.cornerRadius = 18;
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;

    UIButton *change = [self button:@"切换账号" identifier:@"switchAccount"];
    change.backgroundColor = UIColor.systemIndigoColor;
    [change setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    UIButton *fault = [self button:@"模拟缓存故障" identifier:@"simulateStaleCache"];
    UIButton *playerFault = [self button:@"播放器漏更新" identifier:@"simulateStalePlayer"];
    _repair = [self button:@"刷新修复" identifier:@"repair"];
    UIButton *reset = [self button:@"重置" identifier:@"reset"];
    reset.backgroundColor = UIColor.clearColor;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        title, subtitle, card, change, fault, playerFault, _repair, reset
    ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    [stack setCustomSpacing:20 afterView:subtitle];
    [stack setCustomSpacing:20 afterView:card];
    [scroll addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UILayoutGuide *content = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40]
    ]];
    [self refresh];
}

- (void)tapped:(UIButton *)sender {
    _action(sender.accessibilityIdentifier);
    _revision++;
    [self refresh];
}

- (void)refresh {
    _summary.text = _status();
    BOOL cache = [_summary.text isEqualToString:@"缓存未同步"];
    BOOL player = [_summary.text isEqualToString:@"播放器未同步"];
    _summary.textColor = cache || player ? UIColor.systemRedColor : UIColor.labelColor;
    if (cache) _hint.text = @"仍在使用旧缓存，修复时重新请求推荐。";
    else if (player) _hint.text = @"推荐已更新，修复时仅同步播放器。";
    else _hint.text = @"切换账号或模拟故障，通过快照对比各模块的变化。";
    _repair.enabled = cache || player;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!NSProcessInfo.processInfo.environment[@"NAP_DEVICE_SESSION"]) return;
    if (!UIApplication.sharedApplication.idleTimerDisabled) {
        UIApplication.sharedApplication.idleTimerDisabled = YES;
        _changedIdleTimer = YES;
    }
    __weak OCPanel *owner = self;
    [_session startWithCompletion:^{ [owner restoreIdleTimer]; }];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_session stop];
    [self restoreIdleTimer];
}

- (void)restoreIdleTimer {
    if (!_changedIdleTimer) return;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    _changedIdleTimer = NO;
}

- (void)dealloc {
    if (_changedIdleTimer) UIApplication.sharedApplication.idleTimerDisabled = NO;
}
@end
#endif
