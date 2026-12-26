#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA) && os(iOS)
import UIKit

@MainActor struct StateHistory {
    private struct Entry {
        let id = UUID().uuidString
        weak var window: UIWindow?
        // Compare JSON encodings instead of NSNumber equality (true == 1).
        let fields: [String: Data]
    }
    private var entries = [Entry]()

    mutating func capture(_ value: [String: Any], window: UIWindow) -> [String: Any] {
        guard let fields = try? value.mapValues({
            try JSONSerialization.data(withJSONObject: [$0], options: .sortedKeys)
        }) else { return ["error": "invalidState"] }
        let entry = Entry(window: window, fields: fields)
        entries = Array(entries.suffix(15)) + [entry]
        return ["snapshotId": entry.id, "state": value]
    }

    func diff(_ command: [String: Any], window: UIWindow) -> [String: Any] {
        func lookup(_ key: String) -> [String: Data]? {
            entries.first { $0.window === window && $0.id == command[key] as? String }?.fields
        }
        guard let before = lookup("beforeId"), let after = lookup("afterId") else {
            return ["error": "staleSnapshot"]
        }
        let a = Set(before.keys), b = Set(after.keys)
        return ["added": b.subtracting(a).sorted(), "removed": a.subtracting(b).sorted(),
                "changed": a.intersection(b).filter { before[$0] != after[$0] }.sorted()]
    }
}
#endif
