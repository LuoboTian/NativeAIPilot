import SwiftUI
import NAPCore
import PilotAI

@MainActor
final class StudioModel: ObservableObject {
    static let shared = StudioModel()
    @Published private(set) var objc: Bool
    @Published private(set) var allowed: Bool
    @Published private(set) var generation = 1
    @Published private(set) var calls = 0
    @Published private(set) var phase = "idle"
    @Published private(set) var day = ""
    @Published private(set) var message = ""
    @Published var query = "" {
        didSet {
            if query != oldValue, phase != "idle" {
                discard()
                show("idle")
            }
        }
    }

    var busy: Bool { phase == "thinking" }
    private(set) var revision = 0
    private var decision: NAPReviewDecision?
    private var request = UUID()
    private var authority = UUID()
    private var unavailable = false
    private var services: StudioServices?
    private var preview: Task<Void, Never>?
    private let isolated: Bool

    private init(probe: Bool? = nil) {
        var mode: String?
#if DEBUG && NAP_DEVICE_QA
        if let probe { mode = probe ? "objc" : "swift" }
        let env = ProcessInfo.processInfo.environment
        if env["NAP_DEVICE_SESSION"] != nil {
            mode = env["NAP_STUDIO_MODE"] ?? "unconfigured"
        }
#endif
        // Automated tests use synthetic permissions and never change the user's choice.
        isolated = mode != nil
        objc = mode.map { $0 == "objc" } ?? UserDefaults.standard.bool(forKey: "studio.objc")
        allowed = mode.map { $0 == "swift" || $0 == "objc" } ?? UserDefaults.standard.bool(forKey: "studio.allowed")
        rebuild()
    }

#if DEBUG && NAP_DEVICE_QA
    static func lockProbe(objc: Bool) -> StudioModel { StudioModel(probe: objc) }
#endif

    private var unlocked: Bool { !unavailable && UIApplication.shared.isProtectedDataAvailable }

    private func rebuild() {
        let current = authority
        services = try? StudioServices(objc: objc, authorize: { [weak self] in
            guard let self else { return false }
            return self.authority == current && self.allowed && self.unlocked
        }, didRead: { [weak self] in self?.calls += 1 })
        services?.assistant.timeout = 60
        if services == nil { show("failed", "示例服务未就绪。") }
    }

    private func show(_ state: String, _ text: String = "", day: String = "") {
        revision += 1
        phase = state
        message = text
        self.day = day
    }

    private func discard() {
        request = UUID()
        preview?.cancel()
        preview = nil
        decision = nil
        services?.assistant.invalidateSession()
    }

    private func changeAuthority() {
        authority = UUID()
        discard()
        rebuild()
    }

    func select(objc: Bool) {
        guard self.objc != objc else { return }
        self.objc = objc
        if !isolated { UserDefaults.standard.set(objc, forKey: "studio.objc") }
        switchSession()
    }

    func switchSession() {
        generation += 1
        changeAuthority()
        query = ""
        show("invalidated", "已切换测试会话，旧提议已失效。")
    }

    func setAllowed(_ value: Bool) {
        guard allowed != value else { return }
        allowed = value
        if !isolated { UserDefaults.standard.set(value, forKey: "studio.allowed") }
        changeAuthority()
        show(value ? "idle" : "denied", value ? "" : "已关闭查询权限。")
    }

    func protectedDataChanged(available: Bool) {
        unavailable = !available
        changeAuthority()
        query = ""
        if available { show("idle") }
        else { show("locked", "请解锁后重新发起查询。") }
    }

    func ask(_ text: String) {
        query = text
        discard()
        guard unlocked else { show("locked", "请先解锁。"); return }
        guard let assistant = services?.assistant else { show("failed", "服务不可用。"); return }
        let ticket = request
        show("thinking")
        assistant.submit(text, review: { [weak self] _, input, decide in
            guard let self, self.request == ticket, let day = input["day"] else {
                decide(false)
                return
            }
            self.decision = decide
            self.show("review", day: day)
        }, completion: { [weak self] result, error in
            // PilotAI completes on the main queue. NAPCompletion itself is Sendable.
            MainActor.assumeIsolated {
                guard let self, self.request == ticket else { return }
                self.decision = nil
                if let error = error as NSError?, error.domain == NAPAIErrorDomain {
                    switch NAPAIError.Code(rawValue: error.code) {
                    case .needsInput where error.userInfo[NAPAIMissingFieldsKey] as? [String] == ["day"]:
                        self.show("clarify")
                    case .cancelled: self.show("cancelled", "已拒绝本次提议。")
                    case .denied: self.show("denied", "请先打开下方的查询权限。")
                    case .unsupported: self.show("unsupported", "离线示例支持查询今天或明天的开放时间。")
                    case .timedOut: self.show("failed", "确认已超时，请重新查询。")
                    case .invalidReply: self.show("failed", "提议参数无效，未执行查询。")
                    default: self.show("failed", "查询失败，请稍后重试。")
                    }
                } else if self.allowed, self.unlocked, let hours = result?["hours"] {
                    let label = self.day == "today" ? "今天" : "明天"
                    self.show("success", "\(label)开放时间  \(hours)", day: self.day)
                } else {
                    self.show("failed", "暂时无法查看结果。")
                }
            }
        })
    }

    func approve() { resolve(true) }
    func reject() { resolve(false) }
    private func resolve(_ accepted: Bool) {
        guard phase == "review", let decide = decision else { return }
        decision = nil
        show("thinking", day: day)
        decide(accepted)
    }

    func cancel() {
        discard()
        show("cancelled", "已取消查询。")
    }

    func tryShortcut() {
        discard()
        let ticket = request
        show("thinking")
        preview = Task {
            do {
                let result = try await StudioHoursIntent.$inApp.withValue(true) {
                    try await StudioHoursIntent().perform()
                }
                guard request == ticket, let hours = result.value else { return }
                show("success", "今日开放时间  \(hours)", day: "today")
            } catch {
                guard request == ticket else { return }
                let failure = error as? StudioFailure ?? .unavailable
                show(failure.phase, failure.localizedDescription)
            }
        }
    }

    /// Authentication in Shortcuts and the host's current policy are both required.
    func shortcutHours(inApp: Bool) async throws -> String {
        let current = authority
        try Task.checkCancellation()
        guard unlocked else { throw StudioFailure.locked }
        guard allowed && (!isolated || inApp) else { throw StudioFailure.denied }
        guard let pilot = services?.shortcut else { throw StudioFailure.unavailable }
        // NAPCore executes the authorizer on its caller's thread. Keep it on main.
        let fields: [String: String] = try await withCheckedThrowingContinuation { continuation in
            pilot.execute("studio.hours", input: ["day": "today"]) { output, error in
                if let output { continuation.resume(returning: output) }
                else { continuation.resume(throwing: StudioFailure.unavailable) }
            }
        }
        try Task.checkCancellation()
        guard unlocked else { throw StudioFailure.locked }
        guard allowed, current == authority else { throw StudioFailure.denied }
        guard let hours = fields["hours"] else { throw StudioFailure.unavailable }
        return hours
    }
}
