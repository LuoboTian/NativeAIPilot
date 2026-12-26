import AppIntents
import Foundation

enum StudioFailure: LocalizedError {
    case locked, denied, unavailable
    var phase: String {
        switch self {
        case .locked: return "locked"
        case .denied: return "denied"
        case .unavailable: return "failed"
        }
    }
    var errorDescription: String? {
        switch self {
        case .locked: return "请解锁 iPhone 后重新查询。"
        case .denied: return "请先在 Pilot Studio 中允许查询开放时间。"
        case .unavailable: return "工作室查询暂不可用。"
        }
    }
}

struct StudioHoursIntent: AppIntent {
    static var title: LocalizedStringResource = "查询今日开放时间"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @TaskLocal static var inApp = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let model = StudioModel.shared
        do {
            let hours = try await model.shortcutHours(inApp: Self.inApp)
#if DEBUG && NAP_DEVICE_QA
            if !Self.inApp { StudioProof.record(model.objc ? "systemOC" : "systemSwift") }
#endif
            return .result(value: hours, dialog: "工作室今日开放时间为 \(hours)")
        } catch {
#if DEBUG && NAP_DEVICE_QA
            if !Self.inApp { StudioProof.record((error as? StudioFailure)?.phase ?? "failed") }
#endif
            throw error
        }
    }
}

struct StudioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StudioHoursIntent(), phrases: ["用\(.applicationName)查询今日开放时间"],
                    shortTitle: "今日开放时间", systemImageName: "clock")
    }
}
