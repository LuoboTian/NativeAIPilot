import SwiftUI
import NAPCore

@main
struct QuickStart: App {
    private let pilot = NAPPilot(authorizer: { $0 == "demo.echo" })
    @State private var message = "Hello from Swift"
    @State private var result = ""

    init() {
        let echo = NAPCapability(id: "demo.echo", title: "Echo",
                                 inputKeys: ["text"], outputKeys: ["text"]) { input, finish in
            finish(input, nil)
        }
        do {
            try pilot.registerCapabilities([echo])
        } catch {
            _result = State(initialValue: error.localizedDescription)
        }
    }

    var body: some Scene {
        WindowGroup {
            NavigationView {
                Form {
                    Section("Input") {
                        TextField("Message", text: $message)
                        Button("Run demo.echo") {
                            Task {
                                do {
                                    let output = try await pilot.execute("demo.echo", input: ["text": message])
                                    result = output["text"] ?? ""
                                } catch {
                                    result = error.localizedDescription
                                }
                            }
                        }
                    }
                    Section("Native result") {
                        Text(result.isEmpty ? "Waiting for input" : result)
                    }
                }
                .navigationTitle("NativeAIPilot")
            }
            .navigationViewStyle(.stack)
        }
    }
}
