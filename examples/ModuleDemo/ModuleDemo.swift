import SwiftUI
import StreamMocks
#if DEBUG && NAP_DEVICE_QA
import PilotDebug
#endif

@main
struct ModuleDemo: App {
#if DEBUG && NAP_BENCHMARK
    private let benchmark = ModuleBenchmark()
#endif
    @StateObject private var model = ModuleModel()

    var body: some Scene {
        WindowGroup {
#if DEBUG && NAP_BENCHMARK
            if let benchmark {
                BenchmarkScreen(benchmark: benchmark)
            } else {
                content
            }
#else
            content
#endif
        }
    }

    @ViewBuilder private var content: some View {
#if DEBUG && NAP_DEVICE_QA
        if model.mode == "objc" {
            OCView(model: model)
        } else {
            ModuleScreen(model: model).task { await model.connect() }
        }
#else
        ModuleScreen(model: model)
#endif
    }
}

@MainActor
final class ModuleModel: ObservableObject {
    let lab = StreamLab()
    @Published private(set) var revision = 0
    var staleCache: Bool { lab.account.generation != lab.cache.generation }
    var isStale: Bool { staleCache || lab.feed.generation != lab.player.generation }
    var status: String {
        if staleCache { return "缓存未同步" }
        return isStale ? "播放器未同步" : "全部同步"
    }
    var hint: String {
        if staleCache { return "仍在使用旧缓存，修复时重新请求推荐。" }
        return isStale ? "推荐已更新，修复时仅同步播放器。" : "切换账号或模拟故障，观察下方数据。"
    }

    func switchAccount() { lab.switchAccount(); revision += 1 }
    func simulateStaleCache() { lab.simulateStaleCache(); revision += 1 }
    func simulateStalePlayer() { lab.simulateStalePlayer(); revision += 1 }
    func repair() { lab.repair(); revision += 1 }
    func reset() { lab.reset(); revision += 1 }
}

#if DEBUG && NAP_DEVICE_QA
extension ModuleModel {
    var mode: String { ProcessInfo.processInfo.environment["NAP_MODULE_MODE"] ?? "swift" }

    // The host composes adapters, not SDK internals. The original five objects
    // stay alive in StreamLab. No account identifier or content payload is shared.
    func declarations() throws -> [PilotModule] {
        let swift = [
            PilotModule(id: "account", version: "1.0.0", object: lab.account, fields: ["generation"]),
            PilotModule(id: "feed", version: "3.0.0", dependencies: ["cache", "network"],
                        object: lab.feed, fields: ["generation"]),
            PilotModule(id: "player", version: "1.8.0", dependencies: ["feed"],
                        object: lab.player, fields: ["generation", "playing"])
        ]
        guard let objc = StreamAdapters.modules(network: lab.network, cache: lab.cache) as? [PilotModule]
        else { throw PilotModules.Failure.invalidDeclaration }
        return swift + objc
    }

    func catalog() throws -> PilotModules {
        let allowed: Set<String> = mode == "limited" ? ["feed", "player"] :
            ["account", "network", "cache", "feed", "player"]
        return try PilotModules(declarations(), allowing: allowed)
    }

    func connect() async {
        guard ProcessInfo.processInfo.environment["NAP_DEVICE_SESSION"] != nil else { return }
        let previous = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = previous }
        do {
            let read = ["capabilities.list", "modules.list", "runtime.inspect", "runtime.read",
                        "state.read", "state.snapshot", "state.diff"]
            if mode == "author" {
                // Use the exact same files developers copy from SDKAuthor.
                let search = SearchMetrics()
                let index = NAPIndexMetrics()
                defer { withExtendedLifetime((search, index)) {} }
                search.queries = 1
                index.documents = 12
                guard let upstream = StreamAdapters.indexModule(index) as? PilotModule
                else { throw PilotModules.Failure.invalidDeclaration }
                let catalog = try PilotModules([upstream, search.module(dependencies: ["index"])],
                                               allowing: ["search", "index"])
                let session = PilotDebugSession(modules: catalog, authorize: read.contains)
                try await session.connect()
                return
            }
            let methods = Set(mode == "limited" ? read : read + [
                "modules.trace", "ui.tree", "ui.click", "ui.wait", "ui.batch", "agent.run"
            ])
            let session = PilotDebugSession(modules: try catalog(), authorize: methods.contains) { _ in
                PilotPage(revision: String(self.revision), nodes: [
                    PilotNode("status", role: "label", label: self.status),
                    PilotNode("switchAccount", role: "button", label: "切换账号", action: self.switchAccount),
                    PilotNode("simulateStaleCache", role: "button", label: "模拟缓存故障", action: self.simulateStaleCache),
                    PilotNode("simulateStalePlayer", role: "button", label: "播放器漏更新", action: self.simulateStalePlayer),
                    PilotNode("repair", role: "button", label: "刷新修复", enabled: self.isStale, action: self.repair),
                    PilotNode("reset", role: "button", label: "重置", action: self.reset)
                ])
            }
            if methods.contains("modules.trace") {
                lab.onStep = { [weak session] module, event, correlation in
                    let kind: PilotModuleEvent
                    switch event {
                    case .updated: kind = .updated
                    case .reused: kind = .reused
                    case .skipped: kind = .skipped
                    }
                    _ = session?.record(module: module, event: kind, correlation: correlation)
                }
            }
            defer { lab.onStep = nil }
            try await session.connect()
        } catch { print("ModuleDemo QA connection ended") }
    }
}

struct OCView: UIViewControllerRepresentable {
    let model: ModuleModel

    func makeUIViewController(context: Context) -> UIViewController {
        do {
            guard let panel = OCPanel(modules: try model.declarations(), action: { id in
                switch id {
                case "switchAccount": model.switchAccount()
                case "simulateStaleCache": model.simulateStaleCache()
                case "simulateStalePlayer": model.simulateStalePlayer()
                case "repair": model.repair()
                case "reset": model.reset()
                default: break
                }
            }, status: { model.status }) else { throw PilotModules.Failure.invalidDeclaration }
            model.lab.onStep = { [weak panel] module, event, correlation in
                panel?.record(module: module, event: event.rawValue, correlation: correlation)
            }
            return panel
        } catch {
            return UIHostingController(rootView: Text("模块配置无效"))
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
#endif
