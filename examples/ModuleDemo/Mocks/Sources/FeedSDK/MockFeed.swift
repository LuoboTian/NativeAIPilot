public final class MockFeed {
    public private(set) var generation = 1

    package init() {}
    package func display(_ generation: Int) { self.generation = generation }
}
