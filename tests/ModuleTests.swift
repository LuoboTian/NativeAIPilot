import Foundation

@main
@MainActor struct ModuleTests {
    static func traceChecks() throws {
        let window = NSObject(), other = NSObject()
        let first = UUID(), second = UUID()
        var history = StateHistory<NSObject>()
        func snapshot(_ count: Int, tracing: Bool = true) -> String {
            let value: [String: Any] = ["cache.hits": count, "feed.title": "private-value"]
            return history.capture(value, window: window, tracing: tracing)["snapshotId"] as! String
        }
        func event(_ correlation: UUID, _ kind: PilotModuleEvent) {
            precondition(history.record(module: "feed", event: kind, correlation: correlation, window: window))
        }
        func diff(_ a: String, _ b: String, tracing: Bool = true) -> [String: Any] {
            history.diff(["beforeId": a, "afterId": b], window: window, tracing: tracing)
        }
        precondition(!history.record(module: "feed", event: .failed, correlation: first, window: window))
        let start = snapshot(0), empty = snapshot(1)
        precondition(diff(start, empty)["coverage"] as? String == "missing")
        event(first, .updated)
        event(second, .failed)
        event(first, .reused)
        let end = snapshot(2)
        event(second, .skipped)
        let partial = diff(start, end)
        let events = partial["events"] as! [[String: Any]]
        precondition(events.compactMap { $0["flow"] as? Int } == [1, 2, 1])
        precondition(events.compactMap { $0["event"] as? String } == ["updated", "failed", "reused"])
        precondition(partial["reviewModules"] as? [String] == ["feed"])
        precondition(partial["coverage"] as? String == "partial")
        precondition(partial["modulesWithoutEvents"] as? [String] == ["cache"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: partial), as: UTF8.self)
        for hidden in ["private-value", first.uuidString, second.uuidString, start, end] {
            precondition(!json.contains(hidden))
        }
        precondition(diff(end, start)["error"] as? String == "staleSnapshot")
        precondition(diff(end, end)["error"] as? String == "staleSnapshot")
        precondition(diff(end, start, tracing: false)["changed"] as? [String] == ["cache.hits"])
        for _ in 0..<64 { event(first, .updated) }
        let last = snapshot(2)
        precondition(diff(end, last)["coverage"] as? String == "truncated")
        precondition((diff(end, last)["events"] as! [Any]).count == 64)
        precondition((diff(start, end)["events"] as! [Any]).isEmpty)
        precondition(diff(start, end)["coverage"] as? String == "truncated")
        precondition(diff(start, empty)["coverage"] as? String == "missing")
        history.checkWindow(other)
        precondition(diff(end, last)["error"] as? String == "staleSnapshot")
        let old = snapshot(2)
        _ = snapshot(2, tracing: false)
        let fresh = snapshot(2)
        precondition(diff(old, fresh)["error"] as? String == "staleSnapshot")
        for _ in 0..<16 { _ = snapshot(2) }
        precondition(diff(fresh, snapshot(2))["error"] as? String == "staleSnapshot")
        print("PASS event ordering, redaction, missing/partial/truncated evidence, isolation and expiry")
    }

    static func main() throws {
        try traceChecks()
        let root = NSObject()
        func item(_ id: String, _ dependencies: [String] = [], fields: Set<String> = ["count"],
                  version: String = "1.0.0") -> PilotModule {
            PilotModule(id: id, version: version, dependencies: dependencies, object: root, fields: fields)
        }
        func reject(_ modules: [PilotModule], _ expected: PilotModules.Failure, allow: Set<String> = []) {
            do {
                _ = try PilotModules(modules, allowing: allow)
                fatalError("expected rejection")
            } catch let error as PilotModules.Failure { precondition(error == expected) }
            catch { fatalError("unexpected error") }
        }
        let declarations = [item("player", ["feed"]), item("feed", ["cache"]), item("cache")]
        let visible = try PilotModules(declarations, allowing: ["feed", "player"])
        precondition(visible.inventory.map { $0["id"] as? String } == ["feed", "player"])
        precondition((visible.inventory[0]["dependencies"] as? [String]) == [])
        precondition((visible.inventory[1]["dependencies"] as? [String]) == ["feed"])
        let empty = try PilotModules(declarations, allowing: [])
        precondition(empty.inventory.isEmpty && empty.visible.isEmpty)
        reject([item("a"), item("a")], .duplicateID)
        reject([item("a", ["b"])], .unknownModule)
        reject([item("a")], .unknownModule, allow: ["typo"])
        reject([item("a", ["b"]), item("b", ["a"])], .dependencyCycle)
        reject([item("a", ["a"])], .dependencyCycle)
        reject([item("a.b")], .invalidDeclaration)
        reject([item("a", fields: [])], .invalidDeclaration)
        reject([item("a", fields: ["key..count"])], .invalidDeclaration)
        reject([item("a", fields: ["nested.access_token"])], .invalidDeclaration)
        reject([item("a", version: "1\n2")], .invalidDeclaration)
        reject([item("a", ["b", "b"]), item("b")], .invalidDeclaration)
        var ephemeral: NSObject? = NSObject()
        let weakModule = PilotModule(id: "weak", version: "1", object: ephemeral!, fields: ["count"])
        ephemeral = nil
        reject([weakModule], .invalidDeclaration)
        let chain = (0..<128).map { i in item("m\(i)", i == 0 ? [] : ["m\(i - 1)"]) }
        let many = try PilotModules(chain, allowing: Set(chain.map(\.id)))
        precondition(many.inventory.count == 128)
        reject(chain + [item("extra")], .limitExceeded)
        print("PASS module validation, visibility, redacted edges, weak roots, 128-module graph and limits")
    }
}
