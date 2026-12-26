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

    func testStalePlayerOnlyNeedsLocalRepair() {
        lab.simulateStalePlayer()
        XCTAssertEqual(generations, [2, 2, 2, 2, 1])
        XCTAssertTrue(lab.player.playing)
        XCTAssertEqual(lab.network.requests, 2)
        XCTAssertEqual(lab.cache.hits, 0)
        lab.repair()
        lab.repair()
        XCTAssertEqual(generations, [2, 2, 2, 2, 2])
        XCTAssertEqual(lab.network.requests, 2)
        XCTAssertEqual(lab.cache.hits, 0)
    }

    func testOrderedEventsAndFreshCorrelationPerAction() {
        var events = [String]()
        var actions = Set<UUID>()
        var current: UUID?
        lab.onStep = { module, event, id in
            if current == nil {
                XCTAssertTrue(actions.insert(id).inserted)
                current = id
            }
            XCTAssertEqual(id, current)
            events.append("\(module).\(event.rawValue)")
        }

        func verify(_ action: () -> Void, _ expected: [String]) {
            current = nil
            events.removeAll()
            action()
            XCTAssertEqual(events, expected)
        }
        let all = ["account.updated", "network.updated", "cache.updated", "feed.updated", "player.updated"]
        verify(lab.switchAccount, all)
        verify(lab.simulateStaleCache, ["account.updated", "network.updated", "cache.reused",
                                        "feed.updated", "player.updated"])
        verify(lab.repair, Array(all.dropFirst()))
        verify(lab.simulateStalePlayer, Array(all.dropLast()) + ["player.skipped"])
        verify(lab.repair, ["player.updated"])
        verify(lab.repair, [])
        verify(lab.reset, all)
        XCTAssertEqual(actions.count, 6)
    }

    func testEventsTrackRealProgress() {
        var samples = [[Int]]()
        lab.onStep = { [unowned self] _, _, _ in samples.append(self.generations) }
        lab.simulateStalePlayer()
        XCTAssertEqual(samples, [[2, 1, 1, 1, 1], [2, 2, 1, 1, 1], [2, 2, 2, 1, 1],
                                 [2, 2, 2, 2, 1], [2, 2, 2, 2, 1]])
        lab.simulateStaleCache()
        XCTAssertEqual(generations, [3, 3, 2, 2, 2])
        lab.repair()
        XCTAssertEqual(generations, [3, 3, 3, 3, 3])
    }
}
