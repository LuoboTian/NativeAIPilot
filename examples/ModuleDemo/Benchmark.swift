#if DEBUG && NAP_BENCHMARK
import SwiftUI
#if NAP_DEVICE_QA
import PilotDebug
#endif

private class SwiftProbe {
    let generation = 1
    let ready = true
}

private final class LargeProbe: SwiftProbe {
    let payload = String(repeating: "x", count: 400)
}

@MainActor final class ModuleBenchmark {
    private let start = DispatchTime.now().uptimeNanoseconds
    private let run: String
    let mode: String
    let count: Int
    private var startupMs: Double?
    private let swiftObjects: [SwiftProbe]
    private let objc: OCScaleProbe?
#if NAP_DEVICE_QA
    private let session: PilotDebugSession?
    private let qa = true
#else
    private let qa = false
#endif

    init?() {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["NAP_BENCH_MODE"], ["swift", "objc"].contains(mode),
              let rawCount = env["NAP_BENCH_COUNT"], ["10", "50", "100"].contains(rawCount),
              let count = Int(rawCount), let run = env["NAP_BENCH_RUN"],
              UUID(uuidString: run)?.uuidString.lowercased() == run.lowercased() else { return nil }
        self.mode = mode
        self.count = count
        self.run = run
        let oversized = count == 100 && env["NAP_BENCH_OVERSIZE"] == "1"
        if mode == "objc" {
            guard let probe = OCScaleProbe(count: count, oversized: oversized) else { return nil }
            objc = probe
            swiftObjects = []
#if NAP_DEVICE_QA
            session = nil
#endif
        } else {
            objc = nil
            swiftObjects = (0..<count).map { _ in oversized ? LargeProbe() : SwiftProbe() }
#if NAP_DEVICE_QA
            let fields: Set<String> = oversized ? ["generation", "ready", "payload"] : ["generation", "ready"]
            let ids = (0..<count).map { "m\($0)" }
            let declarations = zip(ids, swiftObjects).map { id, object in
                PilotModule(id: id, version: "1.0.0", object: object, fields: fields)
            }
            guard let modules = try? PilotModules(declarations, allowing: Set(ids)) else { return nil }
            let allowed: Set<String> = ["capabilities.list", "modules.list", "runtime.inspect",
                                        "runtime.read", "state.read", "state.snapshot", "state.diff"]
            session = PilotDebugSession(modules: modules, authorize: allowed.contains)
#endif
        }
    }

    func appeared() {
        guard startupMs == nil else { return }
        startupMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        record("start")
#if NAP_DEVICE_QA
        guard ProcessInfo.processInfo.environment["NAP_DEVICE_SESSION"] != nil else { return }
        let idle = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = idle
                record("end")
            }
            if let session {
                do { try await session.connect() }
                catch { session.stop() }
            } else {
                await objc?.start()
            }
        }
#endif
    }

    private func record(_ phase: String) {
        let memory = NAPReadBenchmarkMemory()
        guard let startupMs, memory.footprintBytes > 0, memory.peakBytes > 0 else { return }
        let result: [String: Any] = ["mode": mode, "count": count, "qa": qa,
                                     "startupMs": startupMs, "footprintBytes": memory.footprintBytes,
                                     "peakBytes": memory.peakBytes]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bench-\(run)-\(phase).json")
        do { try JSONSerialization.data(withJSONObject: result).write(to: file, options: .atomic) }
        catch { print("Benchmark sample unavailable") }
    }
}

struct BenchmarkScreen: View {
    let benchmark: ModuleBenchmark
    @State private var details = false
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "square.stack.3d.up").font(.largeTitle).foregroundColor(.indigo)
            Text("模块规模测试").font(.title.bold())
            Text("\(benchmark.mode == "swift" ? "Swift" : "Objective-C") · \(benchmark.count) 个模拟模块")
            Button(details ? "隐藏说明" : "查看说明") { details.toggle() }.buttonStyle(.bordered)
            if details { Text("仅记录启动时间和进程内存，不采集用户数据。") }
        }
        .padding()
        .onAppear { benchmark.appeared() }
    }
}
#endif
