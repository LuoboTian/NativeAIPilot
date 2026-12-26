#if DEBUG && NAP_DEVICE_QA
import PilotDebug
import UIKit

@MainActor extension StudioModel {
    func connectQA() async {
        guard ProcessInfo.processInfo.environment["NAP_DEVICE_SESSION"] != nil else { return }
        let allowed: Set<String> = ["capabilities.list", "state.read", "ui.tree", "ui.click"]
        let session = PilotDebugSession(authorize: allowed.contains, state: {
            try JSONSerialization.data(withJSONObject: [
                "allowed": self.allowed, "objc": self.objc, "calls": self.calls,
                "generation": self.generation, "phase": self.phase, "day": self.day
            ] as [String: Any])
        }) { _ in
            @MainActor func action(_ name: String, enabled: Bool = true, _ run: @escaping () -> Void) -> PilotNode {
                PilotNode(name, role: "button", label: name, enabled: enabled, action: run)
            }
            return PilotPage(revision: String(self.revision), nodes: [
                action("askMissing") { self.ask("工作室几点开门") },
                action("askToday") { self.ask("今天几点开门") },
                action("askTomorrow") { self.ask("明天几点开门") },
                action("askUnsupported") { self.ask("查天气") },
                action("askInvalid") { self.ask("模拟异常") },
                action("askError") { self.ask("模拟服务失败") },
                action("approve", enabled: self.phase == "review", self.approve),
                action("reject", enabled: self.phase == "review", self.reject),
                action("cancel", self.cancel),
                action("switchSession", self.switchSession),
                action("togglePermission") { self.setAllowed(!self.allowed) },
                action("shortcut", self.tryShortcut)
            ])
        }
        let old = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = old }
        do { try await session.connect() }
        catch { session.stop() }
    }
}

/// Local aggregate evidence only. No questions, output values, or device identifiers.
@MainActor enum StudioProof {
    private static let mode = ProcessInfo.processInfo.environment["NAP_STUDIO_PROBE"]
    private static let run = ProcessInfo.processInfo.environment["NAP_STUDIO_RUN"].flatMap(UUID.init(uuidString:))
    private static var counts = [String: Int]()
    private static var checking = false

    static func record(_ key: String) {
        guard let run, mode == "system" || mode == "lock" else { return }
        counts[key, default: 0] += 1
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("studio-proof-\(run.uuidString).json")
        try? JSONEncoder().encode(counts).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Run only on a manually locked QA device. Never substitute a simulated lock.
    static func checkLock() {
        guard mode == "lock", !checking else { return }
        checking = true
        let app = UIApplication.shared
        let swift = StudioModel.lockProbe(objc: false)
        let oc = StudioModel.lockProbe(objc: true)
        var task = UIBackgroundTaskIdentifier.invalid
        func finish() {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
            checking = false
        }
        task = app.beginBackgroundTask(withName: "Studio lock QA") { finish() }
        Task {
            defer { finish() }
            for _ in 0..<110 {
                guard task != .invalid, app.applicationState == .background else { return }
                if !app.isProtectedDataAvailable {
                    for candidate in [swift, oc] {
                        do {
                            _ = try await candidate.shortcutHours(inApp: true)
                            record("unexpectedAccess")
                        } catch StudioFailure.locked where candidate.calls == 0 {
                            record(candidate.objc ? "lockedOC" : "lockedSwift")
                        } catch { record("unexpectedFailure") }
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            record("noLockSignal")
        }
    }
}
#endif
