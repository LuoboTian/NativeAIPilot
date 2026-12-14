#import <XCTest/XCTest.h>

@interface PilotDemoUITests : XCTestCase
@end

@implementation PilotDemoUITests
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
