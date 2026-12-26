import SwiftUI
import NAPCore

@main
struct AgentDemo: App {
    var body: some Scene {
        WindowGroup {
#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA)
            CounterScreen()
#else
            Text("NativeAIPilot")
#endif
        }
    }
}

#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA)
import PilotDebug

// A synthetic Swift model containing both Swift storage and an ObjC getter.
final class Receipt: NSObject {
    var count = 0
    @objc var hasItems: Bool { count > 0 }
}

class SampleBase {
    let source = "fixture"
}

final class SampleCart: SampleBase {
    struct Item { var quantity = 0 }
    enum Phase { case empty, ready(Int) }
    var items = [Item()]
    var phase = Phase.empty
    var note: String?
    let receipt = Receipt()
    let flags = ["local": true, "access_token": false]
    let credentials = ["name": "do not export"]
    weak var parent: SampleCart?
    var computed: Int { 99 } // No stored field.

    func update(_ added: Bool) {
        let count = added ? 1 : 0
        receipt.count = count
        items[0].quantity = count
        note = added ? "Added" : nil
        phase = added ? .ready(count) : .empty
    }
}

@MainActor
final class Counters: NSObject, ObservableObject {
    @objc var rowCount: Int { rows.count }
    @objc func getRowCount() -> Int { -1 } // A KVC lookup would select this unrelated method.
    @objc var currentName: String { names[selected] }
    @objc var pendingNote: String? { added ? "Undo available" : nil }
    @objc var privateNote: String { "Not shared" }
    @objc var accessToken: String { "Never exported" }
    @objc var broken: String {
        NSException(name: .internalInconsistencyException, reason: "Synthetic failure").raise()
        return ""
    }
    private var objectiveC: NAPOCFixture?
    let layout = PilotLayout()
    let cart = SampleCart()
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
            cart.update(added)
            objectiveC?.toggle()
        }
    }

    func state() throws -> Data {
        if ProcessInfo.processInfo.environment["NAP_EDGE_STATE"] == "1" {
            let sample: [String: Any] = added
                ? ["new": NSNull(), "flag": 1, "nested": [1], "value": 0]
                : ["old": NSNull(), "flag": true, "nested": [true], "value": NSNull()]
            return try JSONSerialization.data(withJSONObject: sample)
        }
        return try JSONEncoder().encode(Summary(counts: records.map(\.count), rows: rows.count,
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
#if NAP_DEVICE_QA && !targetEnvironment(simulator)
        guard env["NAP_DEVICE_SESSION"] != nil else { return }
        let idle = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = idle }
#endif
        if let mode = env["NAP_SURFACE"] {
            guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) else { return }
            let panel = DemoPanel(frame: window.bounds.insetBy(dx: 16, dy: 80))
            panel.configure(mode)
            window.addSubview(panel)
            defer { panel.removeFromSuperview() }
            if mode == "objc" {
                let fixture = NAPOCFixture()
                objectiveC = fixture
                await fixture.observeContainer(panel, revision: { String(panel.version) })
                objectiveC = nil
            } else {
                let surface = PilotSurface(container: panel, masked: ["private"], inputs: ["query", "secure"],
                                           back: "back", allowCapture: { [weak window] in
                    $0 === window && mode != "denied"
                })
                let session = PilotDebugSession(authorize: { $0.hasPrefix("ui.") || $0 == "agent.run" || $0 == "capabilities.list" }) {
                    surface.page(in: $0, revision: String(panel.version))
                }
                do { try await session.connect() } catch { print("Panel ended") }
            }
            return
        }
        if env["NAP_OBJC"] != nil {
            let fixture = NAPOCFixture()
            objectiveC = fixture
            await fixture.start()
            objectiveC = nil
            return
        }
        cart.parent = cart
        if env["NAP_OBSERVE"] == "1" {
            let session = PilotDebugSession(observing: ["cart": .init(cart)])
            do { try await session.connect() }
            catch { print("Observation ended") }
            return
        }
        let runtime = PilotRuntimeObject(self, allowed: ["rowCount", "currentName", "pendingNote",
                                                        "accessToken", "missing", "broken"])
        var transient: NSObject? = NSObject()
        let expired = PilotRuntimeObject(transient!, allowed: ["description"])
        transient = nil
        var roots: [String: PilotRuntimeObject] = [
            "counters": runtime, "expired": expired,
            "cart": .init(cart),
            "limitedCart": .init(cart, allowed: ["items.0.quantity", "flags.access_token"]),
            "summary": .init { [weak self] in self.map { ["added": $0.added] } }
        ]
        if env["NAP_EDGE_STATE"] == "1" {
            roots["large"] = .init { ["items": Array(0...32)] }
            roots["deep"] = .init { ["a": ["b": ["c": ["d": ["e": ["f": ["g": 1]]]]]]] }
            roots["bad"] = .init { ["number": Double.infinity] }
        }
        let session = PilotDebugSession(authorize: { method in
            if ["ui.tree", "ui.click", "ui.wait", "capabilities.list", "state.read"].contains(method) {
                return true
            }
            return env["NAP_UIKIT"] != "1" &&
                ["state.snapshot", "state.diff", "runtime.inspect", "runtime.read"].contains(method)
        }, state: state, runtime: roots) { window in
            if env["NAP_UIKIT"] == "1" {
                return .uiKit(window, allowed: ["native.edit"], revision: String(self.revision))
            }
            return self.layout.page(in: window, revision: String(self.revision), nodes: self.nodes)
        }
        do { try await session.connect() }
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
            if ProcessInfo.processInfo.environment["NAP_UIKIT"] == "1" || ProcessInfo.processInfo.environment["NAP_OBJC"] != nil {
                NativeButton(model: model)
            }
            ForEach(model.nodes, id: \.id) { node in
                Group {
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
                }.background(model.layout.anchor(node.id))
            }
        }
    }
}
#endif

#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA)
@MainActor private final class DemoPanel: UIView {
    var version = 0

    func configure(_ mode: String) {
        backgroundColor = .white
        clipsToBounds = true
        overrideUserInterfaceStyle = .light
        let width = bounds.width - 40
        func place(_ view: UIView, _ id: String?, _ y: CGFloat, _ height: CGFloat = 44) {
            view.frame = CGRect(x: 20, y: y, width: width, height: height)
            view.accessibilityIdentifier = id
            addSubview(view)
        }
        let title = UILabel()
        title.text = "Review order"
        title.font = .boldSystemFont(ofSize: 24)
        place(title, nil, 12)
        func button(_ id: String, _ name: String, _ y: CGFloat) {
            let control = UIButton(type: .custom)
            control.backgroundColor = UIColor(red: 0.04, green: 0.39, blue: 0.77, alpha: 1)
            control.setTitle(name, for: .normal)
            control.layer.cornerRadius = 9
            control.addAction(UIAction { [weak self, weak title] _ in
                self?.version += 1
                title?.text = id == "back" ? "Review order" : "Confirmed"
            }, for: .touchUpInside)
            place(control, id, y)
        }
        button("confirm", "Confirm", 66)
        button(mode == "duplicate" ? "confirm" : "covered", "Blocked", 120)
        let cover = UIView()
        cover.backgroundColor = .systemGray4
        cover.isUserInteractionEnabled = false
        place(cover, nil, 120)
        let query = UITextField()
        query.borderStyle = .roundedRect
        query.clipsToBounds = true
        query.addAction(UIAction { [weak self, weak title, weak query] _ in
            self?.version += 1
            title?.text = query?.text == "blue" ? "Filter applied" : "Filter changed"
        }, for: .editingChanged)
        place(query, "query", 174)
        let secret = UITextField()
        secret.isSecureTextEntry = true
        secret.text = "SYNTHETIC-INPUT"
        secret.backgroundColor = .red
        secret.clipsToBounds = true
        place(secret, "secure", 228)
        let privateLabel = UILabel()
        privateLabel.text = "SYNTHETIC-SECRET"
        privateLabel.backgroundColor = .red
        privateLabel.clipsToBounds = true
        place(privateLabel, "private", 282)
        button("back", "Back", 336)
        let list = UIScrollView()
        list.backgroundColor = .systemGray6
        list.showsVerticalScrollIndicator = false
        list.contentSize = CGSize(width: width, height: 520)
        place(list, "list", 390, 160)
        for index in 0..<6 {
            let item = UILabel(frame: CGRect(x: 12, y: 80 * index, width: Int(width - 24), height: 40))
            item.text = "Item " + String(index)
            list.addSubview(item)
        }
        if mode == "unsafe" { place(UIImageView(), nil, 28) }
    }
}
#endif
