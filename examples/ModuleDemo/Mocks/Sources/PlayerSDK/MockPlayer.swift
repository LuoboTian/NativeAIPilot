public final class MockPlayer {
    public private(set) var generation = 1
    public private(set) var playing = true

    package init() {}
    package func play(_ generation: Int) {
        self.generation = generation
        playing = true
    }
}
