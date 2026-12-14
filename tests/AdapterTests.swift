import Foundation
import AppIntents

@main
struct AdapterTests {
    @MainActor static func main() async throws {
        let pilot = NAPPilot(authorizer: { _ in true })
        precondition(NAPInstallGenerated(pilot, SwiftShipment(), nil))
        let output = try await pilot.execute("shipment.lookup", input: ["keyword":"耳机", "period":"lastMonth"])
        precondition(output["status"] == "运输中")

        ShipmentService.demoSignedIn = true
        defer { ShipmentService.demoSignedIn = true }
        let intent = NAP_shipment_lookup_Intent()
        intent.field_keyword = "耳机"
        intent.field_period = "上个月"
        let service = ShipmentService.shared
        let start = service.lookupCount
        _ = try await intent.perform()
        precondition(service.lookupCount == start + 1)
        intent.field_period = "not-a-period"
        do {
            _ = try await intent.perform()
            fatalError("Invalid period reached the handler")
        } catch PilotIntentHost.Failure.invalid {}
        intent.field_period = "上个月"
        ShipmentService.demoSignedIn = false
        do {
            _ = try await intent.perform()
            fatalError("Unauthenticated user reached the handler")
        } catch PilotIntentHost.Failure.denied {}
        precondition(service.lookupCount == start + 1)
        print("Swift registration and App Intent invocation passed")
    }
}
