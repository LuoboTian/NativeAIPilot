import XCTest
import StreamMocks

final class StreamLabTests: XCTestCase {
    private let lab = StreamLab()

    private var generations: [Int] {
        [lab.account.generation, lab.network.generation, lab.cache.generation,
         lab.feed.generation, lab.player.generation]
    }

    func testSwitchAndRepairWhenHealthy() {
        XCTAssertEqual(generations, [1, 1, 1, 1, 1])
        lab.switchAccount()
        XCTAssertEqual(generations, [2, 2, 2, 2, 2])
        lab.repair()
        XCTAssertEqual(lab.network.requests, 2)
        XCTAssertEqual(lab.cache.hits, 0)
        XCTAssertTrue(lab.player.playing)
    }

    func testCacheHitLeavesFeedBehindUntilOneRefresh() {
        lab.simulateStaleCache()
        XCTAssertEqual(generations, [2, 2, 1, 1, 1])
        XCTAssertEqual(lab.network.requests, 1)
        XCTAssertEqual(lab.cache.hits, 1)
        XCTAssertTrue(lab.player.playing)
        lab.repair()
        lab.repair()
        XCTAssertEqual(generations, [2, 2, 2, 2, 2])
        XCTAssertEqual(lab.network.requests, 2)
        XCTAssertEqual(lab.cache.hits, 1)
    }

    func testRepeatedHitsAndResetKeepRegisteredObjects() {
        let roots: [AnyObject] = [lab.account, lab.network, lab.cache, lab.feed, lab.player]
        lab.switchAccount()
        lab.simulateStaleCache()
        lab.simulateStaleCache()
        XCTAssertEqual(generations, [4, 4, 2, 2, 2])
        XCTAssertEqual(lab.cache.hits, 2)
        lab.reset()
        let current: [AnyObject] = [lab.account, lab.network, lab.cache, lab.feed, lab.player]
        XCTAssertEqual(roots.map(ObjectIdentifier.init), current.map(ObjectIdentifier.init))
        XCTAssertEqual(generations, [1, 1, 1, 1, 1])
        XCTAssertEqual(lab.cache.hits, 0)
        XCTAssertEqual(lab.network.requests, 1)
    }
}
