import Foundation
import AccountSDK
import NetworkSDK
import CacheSDK
import FeedSDK
import PlayerSDK

/// Coordinates five synthetic SDKs on the caller's thread. The initial feed is loaded.
public final class StreamLab {
    public let account = MockAccount()
    public let network = MCKNetwork()
    public let cache = MCKCache()
    public let feed = MockFeed()
    public let player = MockPlayer()

    /// SDK-independent observation. The host decides whether to forward these events.
    public enum Event: String { case updated, reused, skipped }
    public var onStep: ((String, Event, UUID) -> Void)?

    public init() {}

    public func switchAccount() {
        let step = operation()
        selectNextAccount(step)
        refresh(step)
    }

    /// The network has selected the new context but the cache serves the old feed.
    public func simulateStaleCache() {
        let step = operation()
        selectNextAccount(step)
        step("network", .updated)
        let previous = cache.reuse()
        step("cache", .reused)
        present(previous, step)
    }

    /// A successful fetch and feed refresh with the final update dropped by the player.
    public func simulateStalePlayer() {
        let step = operation()
        selectNextAccount(step)
        refresh(step, dropPlayback: true)
    }

    public func repair() {
        let step = operation()
        if cache.generation != account.generation {
            refresh(step)
        } else if player.generation != feed.generation {
            play(step)
        }
    }

    /// Keep the registered objects alive across runs.
    public func reset() {
        let step = operation()
        account.reset()
        step("account", .updated)
        network.reset()
        step("network", .updated)
        cache.reset()
        step("cache", .updated)
        present(cache.generation, step)
    }

    private typealias Step = (String, Event) -> Void

    private func operation() -> Step {
        let correlation = UUID()
        return { [onStep] module, event in onStep?(module, event, correlation) }
    }

    private func selectNextAccount(_ step: Step) {
        account.advance()
        step("account", .updated)
        network.selectGeneration(account.generation)
    }

    private func refresh(_ step: Step, dropPlayback: Bool = false) {
        let generation = network.fetch()
        step("network", .updated)
        cache.storeGeneration(generation)
        step("cache", .updated)
        present(generation, step, dropPlayback: dropPlayback)
    }

    private func present(_ generation: Int, _ step: Step, dropPlayback: Bool = false) {
        feed.display(generation)
        step("feed", .updated)
        play(step, dropPlayback: dropPlayback)
    }

    private func play(_ step: Step, dropPlayback: Bool = false) {
        let accepted = player.play(feed.generation, dropUpdate: dropPlayback)
        step("player", accepted ? .updated : .skipped)
    }
}
