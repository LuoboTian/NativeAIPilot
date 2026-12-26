#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA) && os(iOS)
import UIKit

/// Only provide public test data. A nil action makes a node read-only.
@MainActor public struct PilotNode {
    public let id: String
    public let role: String, label: String, enabled: Bool, selected: Bool
    public let action: (() -> Void)?
    weak var control: UIView?
    var frame: CGRect?
    var method: String?
    var perform: ((String) -> Bool)?

    /// For SwiftUI, supply public semantics and a window-space frame from the host.
    public func located(in rect: CGRect) -> Self {
        var node = self
        node.frame = rect
        return node
    }

    public enum Operation: String { case scroll = "ui.scroll", input = "ui.input", back = "ui.back" }

    public init(_ id: String, role: String, label: String, enabled: Bool = true,
                operation: Operation, perform: @escaping (String) -> Bool) {
        self.init(id, role: role, label: label, enabled: enabled)
        self.method = operation.rawValue
        self.perform = perform
    }

    public init(_ id: String, role: String, label: String, enabled: Bool = true,
                selected: Bool = false, action: (() -> Void)? = nil) {
        self.id = id
        self.role = role
        self.label = label
        self.enabled = enabled
        self.selected = selected
        self.action = action
        self.method = action == nil ? nil : "ui.click"
    }

    var fields: [String: Any] {
        var info: [String: Any] = ["nodeId": id, "role": role, "label": label, "enabled": enabled,
                                   "selected": selected, "clickable": action != nil && enabled]
        if let method, enabled { info["action"] = method }
        if let frame { info["frame"] = frame.pilotCoordinates }
        return info
    }
}

/// A host-provided revision must change when a view or its action is rebound.
@MainActor public struct PilotPage {
    let revision: String
    let nodes: [PilotNode]
    var capture: (() -> [String: Any])?
    var failure: String?
    public init(revision: String, nodes: [PilotNode]) {
        self.revision = revision
        self.nodes = nodes
    }

    /// Only inspect explicitly allowed labels, navigation titles and buttons.
    public static func uiKit(_ window: UIWindow, allowed: Set<String>, revision: String) -> PilotPage {
        var nodes = [PilotNode]()
        func visit(_ view: UIView, interactive: Bool) {
            guard !view.isHidden, view.alpha > 0.01,
                  window.bounds.intersects(view.convert(view.bounds, to: window)),
                  !(view is UITextField || view is UITextView) else { return }
            let enabled = interactive && view.isUserInteractionEnabled
            if let id = view.accessibilityIdentifier, allowed.contains(id) {
                let rect = view.convert(view.bounds, to: window).intersection(window.bounds)
                let hit = window.hitTest(CGPoint(x: rect.midX, y: rect.midY), with: nil)
                var node: PilotNode?
                if let button = view as? UIButton {
                    node = PilotNode(id, role: "button", label: button.currentTitle ?? "",
                                     enabled: enabled && button.isEnabled &&
                                     (hit === button || hit?.isDescendant(of: button) == true),
                                     selected: button.isSelected) {
                        [weak button] in button?.sendActions(for: .touchUpInside)
                    }
                } else if let label = view as? UILabel {
                    node = PilotNode(id, role: "label", label: label.text ?? "")
                } else if let bar = view as? UINavigationBar {
                    node = PilotNode(id, role: "heading", label: bar.topItem?.title ?? "")
                }
                if var node {
                    node.control = view
                    node.frame = rect
                    nodes.append(node)
                }
            }
            view.subviews.forEach { visit($0, interactive: enabled) }
        }
        visit(window, interactive: true)
        return PilotPage(revision: revision, nodes: nodes)
    }
}

@MainActor public final class PilotDebugSession {
    private struct Snapshot {
        let id = UUID().uuidString
        let page: PilotPage
        let bounds: CGRect
        weak var window: UIWindow?
    }
    private let authorize: (String) -> Bool
    private let page: (UIWindow) -> PilotPage
    private let state: (() throws -> Data)?
    private let runtime: [String: PilotRuntimeObject]
    private var modules: PilotModules?
    private var history = StateHistory<UIWindow>()
    private let updates = PageUpdates()
    private var streaming = false
    private var watched: Data?
    private var sequence = 0
    private var socket: URLSessionWebSocketTask?
    private var snapshots = [Snapshot]()
    private var session = ""
    private static let instance = UUID().uuidString

    /// Encode a dedicated allowlisted Encodable DTO for state, never an entire model.
    public init(authorize: @escaping (String) -> Bool, state: (() throws -> Data)? = nil,
                runtime: [String: PilotRuntimeObject] = [:],
                page: @escaping (UIWindow) -> PilotPage) {
        self.authorize = authorize
        self.state = state
        self.runtime = runtime
        self.page = page
    }

    /// Modules share one session and one main-actor capture. Method authorization
    /// is checked per request, including for the implicit reads used by state.
    public convenience init(modules: PilotModules, authorize: @escaping (String) -> Bool,
                            page: ((UIWindow) -> PilotPage)? = nil) {
        let roots = modules.visible.mapValues { module in
            PilotRuntimeObject(allowed: module.fields) { module.object }
        }
        self.init(authorize: { method in
            guard authorize(method) else { return false }
            switch method {
            case "modules.trace": return true
            case "modules.list": return authorize("runtime.inspect")
            case "state.read", "state.snapshot", "state.diff":
                return authorize("runtime.inspect") && authorize("runtime.read")
            case "runtime.inspect", "runtime.read", "capabilities.list": return true
            default: return page != nil
            }
        }, state: { try PilotRuntimeObject.capture(roots, requireAll: true) },
           runtime: roots, page: page ?? { _ in PilotPage(revision: "", nodes: []) })
        self.modules = modules
    }

    private var traceAllowed: Bool {
        modules != nil && authorize("modules.trace") && authorize("modules.list") &&
            authorize("state.read") && authorize("state.snapshot") && authorize("state.diff")
    }

    private var activeWindows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap { $0.windows.filter { $0.isKeyWindow && !$0.isHidden } }
    }

    /// Call after a trace-authorized snapshot. Supply a fresh random identifier
    /// per operation, shared by its participating adapters. It never leaves the app.
    @discardableResult
    public func record(module: String, event: PilotModuleEvent, correlation: UUID) -> Bool {
        guard !session.isEmpty, traceAllowed else { history.endTrace(); return false }
        guard modules?.visible[module] != nil else { return false }
        let windows = activeWindows
        guard windows.count == 1, let window = windows.first else { history.endTrace(); return false }
        return history.record(module: module, event: event, correlation: correlation, window: window)
    }

    /// Read-only session for a dedicated test model, without a UI adapter or state DTO.
    public convenience init(observing roots: [String: PilotRuntimeObject],
                            authorize: @escaping (String) -> Bool = { _ in true }) {
        self.init(authorize: { method in
            guard authorize(method) else { return false }
            switch method {
            case "runtime.inspect", "runtime.read", "capabilities.list": return true
            case "state.read", "state.snapshot", "state.diff":
                return authorize("runtime.inspect") && authorize("runtime.read")
            default: return false
            }
        }, state: { try PilotRuntimeObject.capture(roots) }, runtime: roots) { _ in
            PilotPage(revision: "", nodes: [])
        }
    }

    public func stop() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        clearObservations()
        session = ""
        streaming = false
        sequence = 0
    }

    private func clearObservations() {
        snapshots.removeAll()
        updates.clear()
        watched = nil
        history = StateHistory()
    }

    /// Connect only when the QA launcher supplied a single-use pairing ticket.
    public func connect() async throws {
        let env = ProcessInfo.processInfo.environment
#if NAP_DEVICE_QA && !targetEnvironment(simulator)
        guard let id = env["NAP_DEVICE_SESSION"], UUID(uuidString: id) != nil else { return }
        if let ticket = env["NAP_STREAM"], UUID(uuidString: ticket) != nil {
            try await runStream(id, ticket: ticket)
        } else {
            try await runDeviceSession(id)
        }
#else
        guard let ticket = env["NAP_TICKET"], !ticket.isEmpty,
              let port = UInt16(env["NAP_PORT"] ?? ""), port > 0 else { return }
        try await connect(port: port, ticket: ticket)
#endif
    }

#if NAP_DEVICE_QA && !targetEnvironment(simulator)
    private func runStream(_ id: String, ticket: String) async throws {
        stop()
        session = id
        let stream = DeviceStream()
        defer {
            stream.close()
            if session == id { stop() }
        }
        try await stream.open(id: id, ticket: ticket)
        streaming = true
        var nextSample = ProcessInfo.processInfo.systemUptime
        var deadline = ProcessInfo.processInfo.systemUptime + 120
        while session == id && ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            let now = ProcessInfo.processInfo.systemUptime
            if let last = watched, now >= nextSample {
                nextSample = now + 0.06
                if let signature = pageSignature() {
                    if last != signature {
                        watched = signature
                        sequence += 1
                        try await stream.send(["version": 1, "sessionId": id, "event": "ui.changed",
                                               "sequence": sequence])
                    }
                } else {
                    clearObservations()
                }
            }
            guard let cmd = try stream.receive() else {
                try await Task.sleep(nanoseconds: 5_000_000)
                continue
            }
            guard cmd["sessionId"] as? String == id, cmd["version"] as? Int == 1,
                  let request = cmd["requestId"] as? String, let op = cmd["method"] as? String,
                  op != "stop" else { return }
            var reply = execute(op, cmd)
            reply["version"] = 1
            reply["requestId"] = request
            reply["sessionId"] = id
            try await stream.send(reply)
            deadline = ProcessInfo.processInfo.systemUptime + 120
        }
    }

    // Legacy paired file transfers.
    private func runDeviceSession(_ id: String) async throws {
        stop()
        session = id
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nap-" + id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
            if session == id { stop() }
        }
        var index = 0
        var deadline = ProcessInfo.processInfo.systemUptime + 120
        while session == id && ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            let input = directory.appendingPathComponent("in-\(index)")
            guard FileManager.default.fileExists(atPath: input.path),
                  let data = try? Data(contentsOf: input), data.count <= 16384,
                  let cmd = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                try await Task.sleep(nanoseconds: 50_000_000)
                continue
            }
            guard cmd["sessionId"] as? String == id, cmd["version"] as? Int == 1,
                  let request = cmd["requestId"] as? String,
                  let method = cmd["method"] as? String else { return }
            // devicectl checks its destination after writing. Retain both files
            // until the next request confirms that the Mac has consumed the reply.
            if method == "stop" {
                try await Task.sleep(nanoseconds: 250_000_000)
                return
            }
            if index > 0 {
                for prefix in ["in", "out"] {
                    try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(prefix)-\(index - 1)"))
                }
            }
            var reply = execute(method, cmd)
            reply["requestId"] = request
            reply["sessionId"] = id
            reply["version"] = 1
            let output = directory.appendingPathComponent("out-\(index)")
            try JSONSerialization.data(withJSONObject: reply).write(to: output, options: [.atomic, .completeFileProtection])
            if method == "ui.screenshot" || method == "ui.delta" {
                // Never keep screenshots in the session history. Expire even
                // when no subsequent command arrives while the app is running.
                Task {
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    try? FileManager.default.removeItem(at: output)
                }
            }
            index += 1
            deadline = ProcessInfo.processInfo.systemUptime + 120
        }
    }
#else
    public func connect(port: UInt16, ticket: String) async throws {
        stop()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let transport = URLSession(configuration: configuration)
        defer { transport.invalidateAndCancel() }
        let task = transport.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/")!)
        socket = task
        defer { if socket === task { stop() } }
        task.maximumMessageSize = 262144
        task.resume()
        try await withTaskCancellationHandler {
            func send(_ message: [String: Any]) async throws {
                let data = try JSONSerialization.data(withJSONObject: message)
                try await task.send(.string(String(decoding: data, as: UTF8.self)))
            }
            @MainActor func receive() async throws -> [String: Any] {
                guard case .string(let text) = try await task.receive(), socket === task,
                      let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                      obj["version"] as? Int == 1 else { throw URLError(.badServerResponse) }
                return obj
            }
            try await send(["version": 1, "ticket": ticket, "bundle": Bundle.main.bundleIdentifier ?? "",
                            "instance": Self.instance])
            guard let accepted = try await receive()["sessionId"] as? String else { return }
            session = accepted
            while !Task.isCancelled {
                let cmd = try await receive()
                guard cmd["sessionId"] as? String == session, let id = cmd["requestId"] as? String,
                      let op = cmd["method"] as? String else { return }
                try Task.checkCancellation()
                var reply = execute(op, cmd)
                reply["requestId"] = id
                reply["sessionId"] = session
                reply["version"] = 1
                try await send(reply)
            }
        } onCancel: { task.cancel(with: .goingAway, reason: nil) }
    }

#endif

    private func pageSignature() -> Data? {
        guard authorize("ui.watch"), authorize("ui.tree") else { return nil }
        let windows = activeWindows
        if !traceAllowed { history.endTrace() }
        history.checkWindow(windows.count == 1 ? windows.first : nil)
        guard windows.count == 1 else { return nil }
        let visible = page(windows[0])
        guard visible.failure == nil, visible.nodes.count <= 256 else { return nil }
        return try? JSONSerialization.data(withJSONObject: [
            "revision": visible.revision, "nodes": visible.nodes.map(\.fields),
            "window": windows[0].bounds.pilotCoordinates
        ], options: .sortedKeys)
    }

    private func execute(_ op: String, _ cmd: [String: Any]) -> [String: Any] {
        let tracing = traceAllowed
        if !tracing { history.endTrace() }
        func permitted(_ method: String) -> Bool {
            if method == "modules.trace" { return tracing }
            guard authorize(method) else { return false }
            switch method {
            case "ui.watch", "ui.delta", "ui.wait", "ui.click", "ui.scroll", "ui.back", "ui.input", "ui.screenshot": return authorize("ui.tree")
            case "state.snapshot": return authorize("state.read")
            case "state.diff": return authorize("state.read") && authorize("state.snapshot")
            default: return true
            }
        }
        if let plan = cmd["plan"] as? String {
            guard ["agent.run", "ui.batch"].contains(plan), permitted(plan), permitted("ui.wait")
            else { clearObservations(); return ["error": "denied"] }
        }
        guard permitted(op) else {
            clearObservations()
            return ["error": "denied"]
        }
        let windows = activeWindows
        history.checkWindow(windows.count == 1 ? windows.first : nil)
        if op == "capabilities.list" {
            var ops = ["ui.tree", "ui.click", "ui.wait"]
            if windows.count == 1, permitted("ui.tree") {
                if streaming && permitted("ui.watch") { ops += ["ui.watch", "ui.next"] }
                ops.append("ui.delta")
                if permitted("ui.wait") { ops += ["ui.batch", "agent.run"] }
                let visible = page(windows[0])
                for name in ["ui.input", "ui.scroll", "ui.back"] where visible.nodes.contains(where: { $0.method == name }) {
                    ops.append(name)
                }
                if visible.capture != nil { ops.append("ui.screenshot") }
            }
            if state != nil { ops += ["state.read", "state.snapshot", "state.diff"] }
            if modules != nil { ops += ["modules.list", "modules.trace"] }
            if !runtime.isEmpty { ops += ["runtime.inspect", "runtime.read"] }
            return ["methods": ops.filter(permitted), "activeWindows": windows.count]
        }
        guard windows.count == 1, let window = windows.first else {
            clearObservations()
            return ["error": windows.isEmpty ? "inactive" : "ambiguousWindow"]
        }
        if op == "modules.list" {
            guard let modules else { return ["error": "unsupported"] }
            return ["modules": modules.inventory]
        }
        if op == "runtime.inspect" || op == "runtime.read" {
            guard !runtime.isEmpty else { return ["error": "unsupported"] }
            if op == "runtime.inspect" {
                return PilotRuntimeObject.inspect(runtime)
            }
            guard let id = cmd["objectId"] as? String, let entry = runtime[id],
                  let name = cmd["property"] as? String else { return ["error": "unavailableProperty"] }
            return entry.read(name)
        }
        if op == "state.diff" || op == "modules.trace" {
            guard state != nil else { return ["error": "unsupported"] }
            return history.diff(cmd, window: window, tracing: op == "modules.trace")
        }
        if op == "state.read" || op == "state.snapshot" {
            guard let state else { return ["error": "unsupported"] }
            guard let data = try? state(), op != "state.snapshot" || data.count <= 32768,
                  let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return ["error": "invalidState"] }
            if op == "state.snapshot" { return history.capture(value, window: window, tracing: tracing) }
            return ["state": value]
        }
        if op == "agent.run" || op == "ui.batch" {
            return ["allowed": permitted("ui.wait")]
        }
        if op == "ui.watch" {
            guard streaming else { return ["error": "unsupported"] }
            watched = cmd["enabled"] as? Bool == true ? pageSignature() : nil
            return ["watching": watched != nil, "sequence": sequence]
        }
        guard ["ui.delta", "ui.tree", "ui.click", "ui.wait", "ui.input", "ui.scroll", "ui.back", "ui.screenshot"].contains(op) else { return ["error": "unsupported"] }
        let current = page(window)
        if let failure = current.failure { snapshots.removeAll(); return ["error": failure] }
        guard current.nodes.count <= 256, !current.nodes.contains(where: {
            $0.id.isEmpty || $0.id.utf8.count > 128 || $0.label.utf8.count > 1024 ||
            ($0.frame.map { $0.isEmpty || $0.isInfinite } ?? false)
        }) else { return ["error": "invalidSnapshot"] }
        guard !current.nodes.isEmpty else { return ["error": "unsupported"] }
        let fields = current.nodes.map(\.fields)
        guard Set(current.nodes.map(\.id)).count == fields.count else { return ["error": "ambiguousNode"] }
        if op == "ui.tree" || op == "ui.wait" || op == "ui.delta" {
            guard let data = try? JSONSerialization.data(withJSONObject: fields), data.count <= 196608
            else { return ["error": "invalidSnapshot"] }
            let snapshot = Snapshot(page: current, bounds: window.bounds, window: window)
            snapshots = Array(snapshots.suffix(15)) + [snapshot]
            let publicFields = fields.map { node -> [String: Any] in
                guard let action = node["action"] as? String, !permitted(action) else { return node }
                var value = node
                value.removeValue(forKey: "action")
                value["clickable"] = false
                return value
            }
            if op == "ui.delta" {
                var image: [String: Any]?
                if cmd["image"] as? Bool == true {
                    guard permitted("ui.screenshot"), let capture = current.capture else {
                        clearObservations()
                        return ["error": "denied"]
                    }
                    image = capture()
                }
                return updates.delta(window: window, nodes: publicFields, revision: current.revision,
                                     next: snapshot.id, base: cmd["baseId"] as? String, capture: image)
            }
            return ["snapshotId": snapshot.id, "revision": current.revision, "nodes": publicFields,
                    "window": window.bounds.pilotCoordinates]
        }
        guard let old = snapshots.first(where: { $0.id == cmd["snapshotId"] as? String }),
              old.window === window, old.bounds == window.bounds, old.page.revision == current.revision,
              NSArray(array: old.page.nodes.map(\.fields)).isEqual(to: fields),
              zip(old.page.nodes, current.nodes).allSatisfy({ $0.control === $1.control })
        else { return ["error": "staleSnapshot"] }
        if op == "ui.screenshot" {
            guard let capture = current.capture else { return ["error": "denied"] }
            var result = capture()
            result["snapshotId"] = old.id
            return result
        }
        guard let node = current.nodes.first(where: { $0.id == cmd["nodeId"] as? String }),
              node.enabled, node.method == op else { return ["error": "notActionable"] }
        let argument = cmd[op == "ui.input" ? "text" : "direction"] as? String ?? ""
        if op == "ui.input" && (argument.isEmpty || argument.unicodeScalars.count > 128 ||
            argument.rangeOfCharacter(from: .controlCharacters) != nil) { return ["error": "invalidArguments"] }
        if op == "ui.scroll" && !["up", "down"].contains(argument) { return ["error": "invalidArguments"] }
        snapshots.removeAll()
        if let perform = node.perform {
            guard perform(argument) else { return ["error": "notActionable"] }
        } else if let action = node.action {
            action()
        } else { return ["error": "notActionable"] }
        return ["receipt": "dispatched"]
    }
}
#endif
