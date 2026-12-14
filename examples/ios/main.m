#import <UIKit/UIKit.h>
#import "ShipmentService.h"
#import "ShipmentLanguage.h"
#import "ShipmentAI.h"
#import "PilotChat.h"
#import "PilotSpeech.h"

#if DEBUG && TARGET_OS_SIMULATOR
// Exercise the real completion gate without requesting microphone access in UI tests.
@interface PilotSpeech (Fixture)
- (void)didStart;
- (void)resolve:(NSString *)text code:(NAPSpeechError)code;
@end
@interface FixtureSpeech : PilotSpeech
@end
@implementation FixtureSpeech
- (void)requestAccess {
    if ([NSProcessInfo.processInfo.arguments containsObject:@"-FixtureDenied"])
        [self resolve:nil code:NAPSpeechPermissionDenied];
    else [self didStart];
}
- (void)finish {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self resolve:@"上个月买的鼠标到哪了？" code:NAPSpeechNoResult];
        [self resolve:@"上个月的耳机物流" code:NAPSpeechNoResult];
    });
}
- (void)cancel {
    [super cancel];
    [self resolve:@"上个月的耳机物流" code:NAPSpeechNoResult];
}
@end
#endif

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
    NAPAssistant *_assistant;
    NSString *_destination;
    UIButton *_smart;
    UIStackView *_aiActions;
    UIStackView *_choices;
    UISegmentedControl *_account;
    NSUInteger _revision;
    PilotNLU *_language;
    UITextField *_query;
    PilotSpeech *_speech;
    UIButton *_voice;
    UIButton *_cancel;
    UIButton *_lookup;
    UILabel *_parsed;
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
    [_signedIn addTarget:self action:@selector(identityChanged) forControlEvents:UIControlEventValueChanged];
    __weak typeof(self) weakSelf = self;
    NAPAuthorizer authorize = ^BOOL(NSString *identifier) {
        return [identifier isEqual:@"shipment.lookup"] && weakSelf.isSignedIn;
    };
    _pilot = [[NAPPilot alloc] initWithAuthorizer:authorize];
    _assistant = ShipmentAssistant(_orders, authorize);
#if DEBUG
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    if (env[@"NAP_CHAT_ENDPOINT"]) {
        NSURL *url = [NSURL URLWithString:env[@"NAP_CHAT_ENDPOINT"]];
        NSString *format = env[@"NAP_CHAT_FORMAT"] ?: @"chat";
        NSString *model = env[@"NAP_CHAT_MODEL"];
        NAPChatProvider *provider = [[NAPChatProvider alloc] initWithEndpoint:url model:model
            format:[format isEqual:@"messages"] ? NAPClaudeMessages : NAPChatCompletions
            credential:^NSString *{ return NSProcessInfo.processInfo.environment[@"NAP_CHAT_TOKEN"]; }];
        if (provider && [env[@"NAP_CHAT_TOKEN"] length] && [@[@"messages", @"chat"] containsObject:format]) {
            _destination = [NSString stringWithFormat:@"%@ · %@", url.host, model];
            _assistant = ShipmentAssistantWithProvider(_orders, authorize, provider);
        } else {
            _assistant = nil;
        }
    }
#endif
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
    _account = [[UISegmentedControl alloc] initWithItems:@[@"账号 A", @"账号 B"]];
    _account.selectedSegmentIndex = [_orders.account isEqual:@"B"] ? 1 : 0;
    [_account addTarget:self action:@selector(identityChanged) forControlEvents:UIControlEventValueChanged];
    _status.enabled = _account.selectedSegmentIndex == 0;
    UIStackView *controls = Stack(@[login, _account,
        Label(@"账号 A 的耳机订单状态", UIFontTextStyleSubheadline, UIColor.secondaryLabelColor), _status], YES);

    _language = ShipmentLanguage();
    _query = [UITextField new];
    _query.borderStyle = UITextBorderStyleRoundedRect;
    _query.accessibilityIdentifier = @"query";
    _query.accessibilityLabel = @"查询内容";
    _query.text = @"帮我查一下上个月买的耳机物流";
    _query.placeholder = @"上个月买的耳机到哪了？";
    _query.clearButtonMode = UITextFieldViewModeWhileEditing;
    _query.returnKeyType = UIReturnKeySearch;
    [_query addTarget:self action:@selector(lookup) forControlEvents:UIControlEventEditingDidEndOnExit];
    [_query addTarget:self action:@selector(resetResult) forControlEvents:UIControlEventEditingChanged];
    _parsed = Label(@"", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    _parsed.accessibilityIdentifier = @"parsed";
    UIButtonConfiguration *config = UIButtonConfiguration.filledButtonConfiguration;
    config.title = @"查询物流";
    config.image = [UIImage systemImageNamed:@"shippingbox"];
    config.imagePadding = 8;
    config.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    config.buttonSize = UIButtonConfigurationSizeLarge;
    UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    button.accessibilityIdentifier = @"lookup";
    [button addTarget:self action:@selector(lookup) forControlEvents:UIControlEventTouchUpInside];
    _lookup = button;
    _voice = [UIButton buttonWithConfiguration:UIButtonConfiguration.tintedButtonConfiguration primaryAction:nil];
    _voice.accessibilityIdentifier = @"voice";
    [_voice setImage:[UIImage systemImageNamed:@"mic.fill"] forState:UIControlStateNormal];
    [_voice setTitle:@" 语音查询" forState:UIControlStateNormal];
    [_voice addTarget:self action:@selector(toggleVoice) forControlEvents:UIControlEventTouchUpInside];
    _cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    _cancel.accessibilityIdentifier = @"cancelVoice";
    [_cancel setTitle:@"取消" forState:UIControlStateNormal];
    _cancel.hidden = YES;
    [_cancel addTarget:self action:@selector(cancelVoice) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[button, _voice, _cancel]];
    _smart = [UIButton buttonWithConfiguration:UIButtonConfiguration.tintedButtonConfiguration primaryAction:nil];
    _smart.accessibilityIdentifier = @"smart";
    NSString *title = _destination ? @"智能查询 · 在线模型" : @"智能查询 · 模拟模型";
    [_smart setTitle:_assistant ? title : @"模型配置不可用" forState:UIControlStateNormal];
    [_smart setImage:[UIImage systemImageNamed:@"sparkles"] forState:UIControlStateNormal];
    [_smart addTarget:self action:@selector(smartLookup) forControlEvents:UIControlEventTouchUpInside];
    _smart.enabled = _assistant != nil;
    UIButton *example = [UIButton buttonWithType:UIButtonTypeSystem];
    example.accessibilityIdentifier = @"askExample";
    [example setTitle:@"试试追问" forState:UIControlStateNormal];
    [example addTarget:self action:@selector(askExample) forControlEvents:UIControlEventTouchUpInside];
    example.enabled = _smart.enabled;
    _aiActions = [[UIStackView alloc] initWithArrangedSubviews:@[_smart, example]];
    _aiActions.spacing = 12;
    [example setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    _choices = [UIStackView new];
    _choices.distribution = UIStackViewDistributionFillEqually;
    _choices.spacing = 8;
    actions.spacing = 8;
    actions.distribution = UIStackViewDistributionFillEqually;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(backgrounded:)
        name:UIApplicationDidEnterBackgroundNotification object:nil];
    _result = Label(@"", UIFontTextStyleTitle2, UIColor.labelColor);
    _result.accessibilityIdentifier = @"result";
    _count = Label(@"", UIFontTextStyleFootnote, UIColor.secondaryLabelColor);
    _count.accessibilityIdentifier = @"count";
    [self resetResult];
    UIStackView *receipt = Stack(@[
        Label(@"执行结果", UIFontTextStyleHeadline, UIColor.labelColor), _parsed, _result, _choices, _count], YES);
    UIStackView *content = Stack(@[
        Label(@"NativeAIPilot   /   OC Demo", UIFontTextStyleHeadline, self.view.tintColor),
        Label(@"物流查询", UIFontTextStyleLargeTitle, UIColor.labelColor),
        Label(_destination ? @"在线查询需确认  ·  模拟订单" : @"离线解析  ·  模拟订单", UIFontTextStyleBody, UIColor.secondaryLabelColor),
        _query, actions, _aiActions, receipt, controls,
        Label(@"关闭模拟登录后再次查询，检查业务调用次数是否保持不变。", UIFontTextStyleFootnote, UIColor.secondaryLabelColor)
    ], NO);
    content.spacing = 14;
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

- (void)backgrounded:(NSNotification *)notification {
    if (_speech) [self cancelVoice];
    else [self resetResult];
}

- (void)endVoice {
    _speech = nil;
    _voice.enabled = _lookup.enabled = _query.enabled = _signedIn.enabled = _status.enabled = YES;
    _aiActions.hidden = NO;
    _account.enabled = YES;
    _status.enabled = _account.selectedSegmentIndex == 0;
    _lookup.hidden = NO;
    _cancel.hidden = YES;
    [_voice setTitle:@" 语音查询" forState:UIControlStateNormal];
}

- (void)cancelVoice {
    [_speech cancel];
    [self endVoice];
    [self resetResult];
}

- (void)toggleVoice {
    if (_speech) {
        _voice.enabled = NO;
        _result.text = @"正在识别…";
        [_speech finish];
        return;
    }
    [_query resignFirstResponder];
    Class sessionClass = PilotSpeech.class;
#if DEBUG && TARGET_OS_SIMULATOR
    if ([NSProcessInfo.processInfo.arguments containsObject:@"-FixtureSpeech"]) sessionClass = FixtureSpeech.class;
#endif
    _speech = [[sessionClass alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"zh-CN"]];
    _voice.enabled = _lookup.enabled = _query.enabled = _signedIn.enabled = _status.enabled = NO;
    [self invalidateQuery];
    _aiActions.hidden = YES;
    _account.enabled = NO;
    _lookup.hidden = YES;
    _cancel.hidden = NO;
    _parsed.text = @"仅在设备上识别普通话";
    _result.textColor = UIColor.secondaryLabelColor;
    _result.text = @"正在准备麦克风…";
    __weak typeof(self) weakSelf = self;
    [_speech startWithReady:^{
        DemoController *controller = weakSelf;
        if (!controller) return;
        controller->_voice.enabled = YES;
        [controller->_voice setTitle:@" 结束并查询" forState:UIControlStateNormal];
        controller->_result.text = @"请说话，说完点结束并查询";
    } completion:^(NSString *text, NSError *error) {
        [weakSelf handleTranscript:text error:error];
    }];
}

- (void)handleTranscript:(NSString *)text error:(NSError *)error {
    [self endVoice];
    if (text.length && !error) {
        _query.text = text;
        [self lookup];
        return;
    }
    _parsed.text = @"可继续使用文字查询";
    switch (error.code) {
        case NAPSpeechPermissionDenied: _result.text = @"请在设置中允许麦克风和语音识别"; break;
        case NAPSpeechUnavailable: _result.text = @"设备端中文识别暂不可用"; break;
        case NAPSpeechAudioFailure: _result.text = @"麦克风暂不可用"; break;
        case NAPSpeechInterrupted: _result.text = @"录音已中断"; break;
        default: _result.text = @"没有听清，请重试"; break;
    }
}

- (BOOL)isSignedIn { return _signedIn.isOn; }

- (void)identityChanged {
    [_assistant invalidateSession];
    _orders.account = _account.selectedSegmentIndex == 0 ? @"A" : @"B";
    _status.enabled = _account.selectedSegmentIndex == 0;
    _query.text = @"帮我查一下上个月买的耳机物流";
    [self resetResult];
}

- (void)clearChoices {
    for (UIView *view in _choices.arrangedSubviews) [view removeFromSuperview];
    _choices.hidden = YES;
}

- (void)invalidateQuery {
    [self clearChoices];
    _revision++;
    [_assistant cancel];
}

- (void)resetResult {
    [self invalidateQuery];
    ShipmentService.demoSignedIn = _signedIn.isOn;
    _parsed.text = @"试试把耳机换成鼠标或键盘";
    _result.text = @"等待查询";
    _result.textColor = UIColor.secondaryLabelColor;
    [self updateCount];
}

- (void)updateCount {
    _count.text = [NSString stringWithFormat:@"shipment.lookup  ·  业务调用 %lu 次", (unsigned long)_orders.lookupCount];
}

- (void)askExample {
    _query.text = @"帮我查物流";
    [self smartLookup];
}

- (void)addChoice:(NSString *)title action:(dispatch_block_t)action {
    UIButtonConfiguration *style = UIButtonConfiguration.tintedButtonConfiguration;
    style.title = title;
    NSUInteger revision = _revision;
    __weak typeof(self) weakSelf = self;
    UIAction *tap = [UIAction actionWithHandler:^(UIAction *sender) {
        DemoController *controller = weakSelf;
        if (!controller || revision != controller->_revision) return;
        [controller clearChoices];
        action();
    }];
    [_choices addArrangedSubview:[UIButton buttonWithConfiguration:style primaryAction:tap]];
    _choices.hidden = NO;
}

- (void)askForFields:(NSArray<NSString *> *)missing {
    __weak typeof(self) weakSelf = self;
    if ([missing containsObject:@"period"]) {
        _result.text = @"什么时候买的？";
        [self addChoice:@"上个月" action:^{
            DemoController *controller = weakSelf;
            if (!controller) return;
            controller->_query.text = @"查上个月的物流";
            [controller smartLookup];
        }];
    } else if ([missing containsObject:@"keyword"]) {
        _result.text = @"上个月买的哪件商品？";
        for (NSString *item in @[@"耳机", @"鼠标", @"键盘"]) {
            [self addChoice:item action:^{
                DemoController *controller = weakSelf;
                if (!controller) return;
                controller->_query.text = [NSString stringWithFormat:@"上个月买的%@到哪了？", item];
                [controller smartLookup];
            }];
        }
    } else {
        return;
    }
    _result.textColor = UIColor.labelColor;
    [self addChoice:@"取消" action:^{ [weakSelf resetResult]; }];
}

- (void)smartLookup {
    [_query resignFirstResponder];
    [self invalidateQuery];
    NSString *query = [_query.text copy];
    if (_destination && self.isSignedIn && query.length) {
        _parsed.text = _destination;
        _result.text = [NSString stringWithFormat:@"发送这句话和可用工具描述？\n“%@”", query];
        _result.textColor = UIColor.labelColor;
        __weak typeof(self) weakSelf = self;
        [self addChoice:@"允许本次发送" action:^{ [weakSelf submitQuery:query]; }];
        [self addChoice:@"取消" action:^{ [weakSelf resetResult]; }];
        return;
    }
    [self submitQuery:query];
}

- (void)submitQuery:(NSString *)query {
    NSUInteger revision = _revision;
    _orders.status = [_status titleForSegmentAtIndex:_status.selectedSegmentIndex];
    _parsed.text = _destination ?: @"模拟模型 · 仅在本机运行";
    _result.text = @"正在查询…";
    _result.textColor = UIColor.secondaryLabelColor;
    __weak typeof(self) weakSelf = self;
    [_assistant submit:query review:^(NSString *identifier, NAPFields *input, NAPReviewDecision decide) {
        DemoController *controller = weakSelf;
        if (!controller || revision != controller->_revision) return;
        controller->_parsed.text = [NSString stringWithFormat:@"账号 %@ · 上个月 · %@",
                                    controller->_orders.account, input[@"keyword"]];
        controller->_result.text = @"确认查询这件商品的物流？";
        controller->_result.textColor = UIColor.labelColor;
        [controller addChoice:@"确认查询" action:^{ decide(YES); }];
        [controller addChoice:@"取消" action:^{ decide(NO); }];
    } completion:^(NAPFields *output, NSError *error) {
        DemoController *controller = weakSelf;
        if (!controller || revision != controller->_revision) return;
        [controller clearChoices];
        NSString *message = output[@"status"];
        if (error) {
            switch (error.code) {
                case NAPAIDenied: message = @"请先登录"; break;
                case NAPAINeedsInput: message = @"请说明商品和购买时间"; break;
                case NAPAIUnsupported: message = @"暂不支持这条指令，请试试文字查询"; break;
                case NAPAIUnavailable: message = @"模型服务不可用，请试试文字查询"; break;
                case NAPAIInvalidReply: message = @"模型回复无效，未执行查询"; break;
                case NAPAICancelled: [controller resetResult]; return;
                case NAPAITimedOut: message = @"查询超时"; break;
                default: message = @"本次查询未完成"; break;
            }
        }
        controller->_result.text = message;
        controller->_result.textColor = error ? UIColor.systemRedColor : UIColor.systemIndigoColor;
        if (error.code == NAPAINeedsInput) [controller askForFields:error.userInfo[NAPAIMissingFieldsKey]];
        [controller updateCount];
    }];
}

- (void)lookup {
    [self invalidateQuery];
    [_query resignFirstResponder];
    NAPCommand *command = [_language parse:_query.text];
    if (!command) {
        _parsed.text = @"示例：上个月买的鼠标到哪了？";
        _result.text = @"未识别，请说明上个月购买的商品和物流需求";
        _result.textColor = UIColor.systemOrangeColor;
        return;
    }
    _parsed.text = [NSString stringWithFormat:@"%@  ·  %@  ·  %@", command.identifier,
                    command.input[@"keyword"], command.input[@"period"]];
    _orders.status = [_status titleForSegmentAtIndex:_status.selectedSegmentIndex];
    [_pilot execute:command.identifier input:command.input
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
