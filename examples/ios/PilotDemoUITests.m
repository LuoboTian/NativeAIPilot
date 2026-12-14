#import <XCTest/XCTest.h>

@interface PilotDemoUITests : XCTestCase
@end

@implementation PilotDemoUITests
- (void)testSimulatedAssistant {
    XCUIApplication *app = [XCUIApplication new];
    app.launchArguments = @[@"-ResetDemoLogin"];
    [app launch];
    XCUIElement *smart = app.buttons[@"smart"];
    [smart tap];
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"运输中");
    [app.buttons[@"已签收"] tap];
    [smart tap];
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"已签收");
    [app.switches[@"signedIn"] tap];
    [smart tap];
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"请先登录");
    XCTAssertTrue([app.staticTexts[@"count"].label hasSuffix:@"业务调用 2 次"]);
    [app.switches[@"signedIn"] tap];
}

- (void)testVoiceDenied {
    XCUIApplication *app = [XCUIApplication new];
    app.launchArguments = @[@"-ResetDemoLogin", @"-FixtureSpeech", @"-FixtureDenied"];
    [app launch];
    [app.buttons[@"voice"] tap];
    XCTAssertTrue([app.staticTexts[@"result"].label containsString:@"允许麦克风"]);
    XCTAssertTrue([app.staticTexts[@"count"].label hasSuffix:@"业务调用 0 次"]);
    [app.buttons[@"lookup"] tap];
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"运输中");
}

- (void)testVoiceTranscript {
    XCUIApplication *app = [XCUIApplication new];
    app.launchArguments = @[@"-ResetDemoLogin", @"-FixtureSpeech"];
    [app launch];
    XCUIElement *voice = app.buttons[@"voice"];
    XCTAssertTrue([voice waitForExistenceWithTimeout:10]);
    [voice tap];
    [app.buttons[@"cancelVoice"] tap];
    XCTAssertTrue([app.staticTexts[@"count"].label hasSuffix:@"业务调用 0 次"]);
    [voice tap];
    [voice tap];
    XCTAssertEqualObjects(app.textFields[@"query"].value, @"上个月买的鼠标到哪了？");
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"找到多笔订单，请进一步指定订单");
    XCTAssertTrue([app.staticTexts[@"count"].label hasSuffix:@"业务调用 1 次"]);
    [app.switches[@"signedIn"] tap];
    [voice tap];
    [voice tap];
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"请先登录");
    XCTAssertTrue([app.staticTexts[@"count"].label hasSuffix:@"业务调用 1 次"]);
    [app.switches[@"signedIn"] tap];
}

- (void)testQueryAndRevoke {
    XCUIApplication *app = [XCUIApplication new];
    app.launchArguments = @[@"-ResetDemoLogin"];
    [app launch];
    XCUIElement *lookup = app.buttons[@"lookup"];
    XCTAssertTrue([lookup waitForExistenceWithTimeout:10]);
    [lookup tap];
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"运输中");
    XCTAssertEqualObjects(app.staticTexts[@"parsed"].label, @"shipment.lookup  ·  耳机  ·  lastMonth");
    [app.buttons[@"已签收"] tap];
    [lookup tap];
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"已签收");
    [app.switches[@"signedIn"] tap];
    [lookup tap];
    XCTAssertEqualObjects(app.staticTexts[@"result"].label, @"请先登录");
    XCTAssertTrue([app.staticTexts[@"count"].label hasSuffix:@"业务调用 2 次"]);
    [app.switches[@"signedIn"] tap];
    XCUIElement *query = app.textFields[@"query"];
    [query tap];
    [query typeText:@"x"];
    [lookup tap];
    XCTAssertTrue([app.staticTexts[@"result"].label hasPrefix:@"未识别"]);
    XCTAssertTrue([app.staticTexts[@"count"].label hasSuffix:@"业务调用 2 次"]);
}
@end
