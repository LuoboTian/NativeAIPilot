/// A generation number stands in for a new account context. No user data is stored.
public final class MockAccount {
    public private(set) var generation = 1

    package init() {}
    package func advance() { generation += 1 }
    package func reset() { generation = 1 }
}
