#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA)
import Foundation

/// Fixed vocabulary only. Events never carry a field value or host message.
@objc(NAPPilotModuleEvent) public enum PilotModuleEvent: Int {
    case updated, reused, skipped, failed

    fileprivate var name: String {
        switch self {
        case .updated: return "updated"
        case .reused: return "reused"
        case .skipped: return "skipped"
        case .failed: return "failed"
        }
    }
}

@MainActor struct StateHistory<Window: AnyObject> {
    private struct Event {
        let module: String
        let event: PilotModuleEvent
        let correlation: UUID
    }

    // Only the active interval owns its log. Permission loss, a window change
    // or stop releases it even if state.diff can still use an old snapshot.
    private final class Log {
        weak var window: Window?
        var count = 0
        var events = [Event]()

        init(window: Window) { self.window = window }
    }

    private struct Entry {
        let id = UUID().uuidString
        weak var window: Window?
        weak var log: Log?
        let cursor: Int
        // Compare JSON encodings instead of NSNumber equality (true == 1).
        let fields: [String: Data]
    }
    private var entries = [Entry]()
    private var log: Log?

    mutating func endTrace() { log = nil }

    mutating func checkWindow(_ window: Window?) {
        if window == nil || log?.window !== window { endTrace() }
    }

    mutating func record(module: String, event: PilotModuleEvent, correlation: UUID, window: Window) -> Bool {
        guard let log, log.window === window else { endTrace(); return false }
        if log.events.count == 64 { log.events.removeFirst() }
        log.events.append(Event(module: module, event: event, correlation: correlation))
        log.count += 1
        return true
    }

    mutating func capture(_ value: [String: Any], window: Window, tracing: Bool = false) -> [String: Any] {
        if !tracing || log?.window !== window { endTrace() }
        guard let fields = try? value.mapValues({
            try JSONSerialization.data(withJSONObject: [$0], options: .sortedKeys)
        }) else { return ["error": "invalidState"] }
        if tracing && log == nil { log = Log(window: window) }
        let entry = Entry(window: window, log: log, cursor: log?.count ?? 0, fields: fields)
        entries = Array(entries.suffix(15)) + [entry]
        return ["snapshotId": entry.id, "state": value]
    }

    func diff(_ command: [String: Any], window: Window, tracing: Bool = false) -> [String: Any] {
        func lookup(_ key: String) -> Int? {
            entries.firstIndex { $0.window === window && $0.id == command[key] as? String }
        }
        guard let start = lookup("beforeId"), let end = lookup("afterId") else {
            return ["error": "staleSnapshot"]
        }
        let before = entries[start].fields, after = entries[end].fields
        let a = Set(before.keys), b = Set(after.keys)
        let added = b.subtracting(a), removed = a.subtracting(b)
        let changed = a.intersection(b).filter { before[$0] != after[$0] }
        var result: [String: Any] = ["added": added.sorted(), "removed": removed.sorted(),
                                     "changed": changed.sorted()]
        guard tracing else { return result }
        guard start < end, let log, entries[start].log === log, entries[end].log === log else {
            return ["error": "staleSnapshot"]
        }
        // Cursors count all accepted events, including evictions. A late query
        // must never include events after its second snapshot.
        let offset = log.count - log.events.count
        let low = entries[start].cursor - offset, high = entries[end].cursor - offset
        let events = log.events[max(0, low)..<max(0, high)]
        var flows = [UUID: Int]()
        result["events"] = events.map { item -> [String: Any] in
            let flow = flows[item.correlation] ?? (flows.count + 1)
            flows[item.correlation] = flow
            return ["flow": flow, "module": item.module, "event": item.event.name]
        }
        let affected = added.union(removed).union(changed).compactMap { $0.split(separator: ".").first.map(String.init) }
        let missing = Set(affected).subtracting(events.map(\.module))
        result["modulesWithoutEvents"] = missing.sorted()
        let truncated = low < high && low < 0
        result["coverage"] = truncated ? "truncated" : events.isEmpty ? "missing" :
            missing.isEmpty ? "observed" : "partial"
        // These are leads for review, never proof that a module caused a fault.
        result["reviewModules"] = Set(events.filter { $0.event != .updated }.map(\.module)).sorted()
        return result
    }
}
#endif
