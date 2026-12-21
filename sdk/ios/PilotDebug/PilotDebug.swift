#if DEBUG && targetEnvironment(simulator) && os(iOS)
import UIKit

/// Only provide public test data. A nil action makes a node read-only.
@MainActor public struct PilotNode {
    public let id: String
    public let role: String, label: String, enabled: Bool, selected: Bool
    public let action: (() -> Void)?
    weak var control: UIView?

    public init(_ id: String, role: String, label: String, enabled: Bool = true,
                selected: Bool = false, action: (() -> Void)? = nil) {
        self.id = id
        self.role = role
        self.label = label
        self.enabled = enabled
        self.selected = selected
        self.action = action
    }

    var fields: [String: Any] {
        ["nodeId": id, "role": role, "label": label, "enabled": enabled,
         "selected": selected, "clickable": action != nil]
    }
}

/// A host-provided revision must change when a view or its action is rebound.
@MainActor public struct PilotPage {
    let revision: String
    let nodes: [PilotNode]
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
                var node: PilotNode?
                if let button = view as? UIButton {
                    node = PilotNode(id, role: "button", label: button.currentTitle ?? "",
                                     enabled: enabled && button.isEnabled, selected: button.isSelected) {
                        [weak button] in button?.sendActions(for: .touchUpInside)
                    }
                } else if let label = view as? UILabel {
                    node = PilotNode(id, role: "label", label: label.text ?? "")
                } else if let bar = view as? UINavigationBar {
                    node = PilotNode(id, role: "heading", label: bar.topItem?.title ?? "")
                }
                if var node {
                    node.control = view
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
        weak var window: UIWindow?
    }
    private let authorize: (String) -> Bool
    private let page: (UIWindow) -> PilotPage
    private let state: (() throws -> Data)?
    private var socket: URLSessionWebSocketTask?
    private var snapshots = [Snapshot]()
    private var session = ""
    private static let instance = UUID().uuidString

    /// Encode a dedicated allowlisted Encodable DTO for state, never an entire model.
    public init(authorize: @escaping (String) -> Bool, state: (() throws -> Data)? = nil,
                page: @escaping (UIWindow) -> PilotPage) {
        self.authorize = authorize
        self.state = state
        self.page = page
    }

    public func stop() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        snapshots.removeAll()
        session = ""
    }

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

    private func execute(_ op: String, _ cmd: [String: Any]) -> [String: Any] {
        func permitted(_ method: String) -> Bool {
            authorize(method) && (method != "ui.wait" || authorize("ui.tree"))
        }
        guard permitted(op) else {
            snapshots.removeAll()
            return ["error": "denied"]
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap { $0.windows.filter { $0.isKeyWindow && !$0.isHidden } }
        if op == "capabilities.list" {
            var ops = ["ui.tree", "ui.click", "ui.wait"]
            if state != nil { ops.append("state.read") }
            return ["methods": ops.filter(permitted), "activeWindows": windows.count]
        }
        guard windows.count == 1, let window = windows.first else {
            snapshots.removeAll()
            return ["error": windows.isEmpty ? "inactive" : "ambiguousWindow"]
        }
        if op == "state.read" {
            guard let state else { return ["error": "unsupported"] }
            guard let value = try? JSONSerialization.jsonObject(with: state()) as? [String: Any]
            else { return ["error": "invalidState"] }
            return ["state": value]
        }
        guard ["ui.tree", "ui.click", "ui.wait"].contains(op) else { return ["error": "unsupported"] }
        let current = page(window)
        guard !current.nodes.contains(where: { $0.id.isEmpty }) else { return ["error": "invalidSnapshot"] }
        guard !current.nodes.isEmpty else { return ["error": "unsupported"] }
        let fields = current.nodes.map(\.fields)
        guard Set(current.nodes.map(\.id)).count == fields.count else { return ["error": "ambiguousNode"] }
        if op != "ui.click" {
            let snapshot = Snapshot(page: current, window: window)
            snapshots = Array(snapshots.suffix(15)) + [snapshot]
            return ["snapshotId": snapshot.id, "revision": current.revision, "nodes": fields]
        }
        guard let old = snapshots.first(where: { $0.id == cmd["snapshotId"] as? String }),
              old.window === window, old.page.revision == current.revision,
              NSArray(array: old.page.nodes.map(\.fields)).isEqual(to: fields),
              let index = current.nodes.firstIndex(where: { $0.id == cmd["nodeId"] as? String }),
              old.page.nodes[index].control === current.nodes[index].control
        else { return ["error": "staleSnapshot"] }
        let node = current.nodes[index]
        guard node.enabled, let action = node.action else { return ["error": "notActionable"] }
        snapshots.removeAll()
        action()
        return ["receipt": "dispatched"]
    }
}
#endif
