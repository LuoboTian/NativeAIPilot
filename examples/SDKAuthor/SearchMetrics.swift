#if DEBUG && NAP_DEVICE_QA
import PilotDebug

/// Retain this non-sensitive projection in the QA host and update it on the main thread.
@MainActor final class SearchMetrics {
    var queries = 0
    var pending = false

    func module(dependencies: [String] = []) -> PilotModule {
        PilotModule(id: "search", version: "1.0.0", dependencies: dependencies,
                    object: self, fields: ["queries", "pending"])
    }
}
#endif
