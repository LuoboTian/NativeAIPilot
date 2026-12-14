import SwiftUI
import NAPCore

final class StudioService {
    /// @NAP studio.status|查询工作室状态||status|app,ai,appIntent
    func nap_status(_ input: [String: String], completion: @escaping NAPCompletion) {
        completion(["status": "Open until 18:00"], nil)
    }
}

// Both entry points may read this fictional public status.
func studioPilot(source: NAPBindings.Source) throws -> NAPPilot {
    let pilot = NAPPilot(authorizer: { $0 == "studio.status" })
    try NAPBindings.install(on: pilot, service: StudioService(), source: source)
    return pilot
}

enum PilotIntentHost {
    static func run(_ id: String, input: [String: String]) async throws -> String {
        let pilot = try studioPilot(source: .appIntent)
        let output = try await pilot.execute(id, input: input)
        return output["status"] ?? "Unavailable"
    }
}

@main
struct StudioDemo: App {
    @State private var status = "Ready to query"

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 20) {
                Image(systemName: "clock").font(.largeTitle)
                Text("Studio hours").font(.title.bold())
                Text(status)
                Button("Check status") {
                    Task {
                        do {
                            let pilot = try studioPilot(source: .app)
                            let output = try await pilot.execute("studio.status", input: [:])
                            status = output["status"] ?? "Unavailable"
                        } catch {
                            status = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                Text("Generated AI tools: \(NAPBindings.tools.count)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
