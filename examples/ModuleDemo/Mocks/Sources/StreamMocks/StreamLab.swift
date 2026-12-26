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

    public init() {}

    public func switchAccount() {
        selectNextAccount()
        refresh()
    }

    /// Reuse the previous account's feed instead of fetching for the new generation.
    public func simulateStaleCache() {
        selectNextAccount()
        present(cache.reuse())
    }

    public func repair() {
        guard cache.generation != account.generation else { return }
        refresh()
    }

    /// Keep the registered objects alive across runs.
    public func reset() {
        account.reset()
        network.reset()
        cache.reset()
        present(cache.generation)
    }

    private func selectNextAccount() {
        account.advance()
        network.selectGeneration(account.generation)
    }

    private func refresh() {
        cache.storeGeneration(network.fetch())
        present(cache.generation)
    }

    private func present(_ generation: Int) {
        feed.display(generation)
        player.play(feed.generation)
    }
}
