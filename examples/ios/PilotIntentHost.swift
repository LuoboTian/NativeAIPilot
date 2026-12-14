import Foundation

// App-owned boundary: only a shipment status may be spoken.
@MainActor
enum PilotIntentHost {
    enum Failure: LocalizedError {
        case unavailable, denied, invalid
        var errorDescription: String? {
            switch self {
            case .denied: return "请在应用中登录后重试"
            case .invalid: return "请输入商品名称，时间范围请选择上个月"
            case .unavailable: return "查询暂不可用"
            }
        }
    }

    static func run(_ id: String, input: [String: String]) async throws -> String {
        try Task.checkCancellation()
        guard let pilot = NAPIntentPilot() else { throw Failure.unavailable }
        guard let keyword = input["keyword"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !keyword.isEmpty, let period = input["period"], ["上个月", "上月", "lastMonth"].contains(period)
        else { throw Failure.invalid }
        let account = ShipmentService.shared.account
        let output: [String: String]
        do {
            output = try await pilot.execute(id, input: ["keyword": keyword, "period": "lastMonth"])
        } catch let error as NSError where error.domain == NAPErrorDomain && error.code == NAPError.denied.rawValue {
            throw Failure.denied
        }
        guard let status = output["status"] else { throw Failure.unavailable }
        try Task.checkCancellation()
        guard ShipmentService.demoSignedIn, ShipmentService.shared.account == account else { throw Failure.denied }
        return status
    }
}
