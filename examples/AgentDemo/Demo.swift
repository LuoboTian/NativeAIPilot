import SwiftUI
import NAPCore

@main
struct AgentDemo: App {
    var body: some Scene {
        WindowGroup {
#if DEBUG && targetEnvironment(simulator)
            CounterScreen()
#else
            Text("NativeAIPilot")
#endif
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
import PilotDebug

@MainActor
final class Counters: ObservableObject {
    @Published var selected = 0
    @Published var settings = false
    @Published var added = false
    @Published var revision = 0
    @Published var rendered = false
    let names = ["A", "B", "C"]
    private var records = (0..<3).map { index in Array((index * 10000)..<((index + 1) * 10000)) }
    private var rows = (0..<3).flatMap { index in Array((index * 10000)..<(index * 10000 + 300)) }

    private struct Summary: Encodable {
        let counts: [Int]
        let rows: Int
        let unique: Int
    }

    func edit() {
        change {
            if added {
                records[selected].removeLast()
                rows.removeLast()
            } else {
                records[selected].append(30000)
                rows.append(30000)
            }
            added.toggle()
        }
    }

    func state() throws -> Data {
        try JSONEncoder().encode(Summary(counts: records.map(\.count), rows: rows.count,
                                         unique: Set(rows).count))
    }

    func change(_ action: () -> Void) {
        action()
        revision += 1
    }

    var nodes: [PilotNode] {
        if settings {
            if !rendered { return [PilotNode("pending", role: "status", label: "Opening")] }
            return [PilotNode("sheet", role: "dialog", label: "Preferences"),
                    PilotNode("title", role: "heading", label: "Settings"),
                    PilotNode("back", role: "button", label: "Back") { self.change { self.settings = false; self.rendered = false } }]
        }
        var result = names.indices.map { i in
            PilotNode("row.\(i)", role: "row", label: names[i], enabled: !added, selected: i == selected) {
                self.change { self.selected = i }
            }
        }
        result.append(PilotNode("edit", role: "button", label: added ? "Undo" : "Add") {
            self.edit()
        })
        result.append(PilotNode("settings", role: "button", label: "Settings") {
            self.change { self.settings = true }
        })
        result.append(PilotNode("noop", role: "button", label: "No change") {})
        return result
    }

    func run() async {
        let env = ProcessInfo.processInfo.environment
        guard let token = env["NAP_TICKET"], let port = UInt16(env["NAP_PORT"] ?? "") else { return }
        let session = PilotDebugSession(authorize: { ["ui.tree", "ui.click", "ui.wait", "capabilities.list",
                                                     "state.read"].contains($0) },
                                        state: state) { window in
            if env["NAP_UIKIT"] == "1" {
                return .uiKit(window, allowed: ["native.edit"], revision: String(self.revision))
            }
            return PilotPage(revision: String(self.revision), nodes: self.nodes)
        }
        do { try await session.connect(port: port, ticket: token) }
        catch { print("Debug session ended") }
    }
}

struct NativeButton: UIViewRepresentable {
    let model: Counters

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.accessibilityIdentifier = "native.edit"
        button.addAction(UIAction { _ in model.edit() }, for: .touchUpInside)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.setTitle(model.added ? "Undo" : "Add", for: .normal)
    }
}

struct CounterScreen: View {
    @StateObject private var model = Counters()
    var body: some View {
        content
            .sheet(isPresented: $model.settings) {
                content.onAppear { model.rendered = true }
                    .interactiveDismissDisabled()
            }
            .task { await model.run() }
    }

    private var content: some View {
        List {
            if ProcessInfo.processInfo.environment["NAP_UIKIT"] == "1" {
                NativeButton(model: model)
            }
            ForEach(model.nodes, id: \.id) { node in
                if node.id == "pending" {
                    ProgressView()
                } else if node.role == "dialog" {
                    Text(node.label).font(.caption)
                } else if node.role == "heading" {
                    Text(node.label).font(.title)
                } else {
                    Button { node.action?() } label: {
                        HStack {
                            Text(node.label)
                            if node.selected { Image(systemName: "checkmark") }
                        }
                    }.disabled(!node.enabled)
                }
            }
        }
    }
}
#endif
