import NAPCore

final class MessageService {
    /// @NAP demo.echo|Echo a message|text|text|app,ai
    func nap_echo(_ input: [String: String], completion: @escaping NAPCompletion) {
        completion(input, nil)
    }

    /// @NAP demo.local|Local status||status|app
    func nap_status(_ input: [String: String], completion: @escaping NAPCompletion) {
        completion(["status": "ready"], nil)
    }
}

let service = MessageService()
let pilot = NAPPilot(authorizer: { $0 == "demo.echo" || $0 == "demo.local" })
try NAPBindings.install(on: pilot, service: service)
let result = try await pilot.execute("demo.echo", input: ["text": "Hello from NAPPlugin"])
print(result["text"] ?? "")
let status = try await pilot.execute("demo.local", input: [:])
precondition(status["status"] == "ready")

let assistant = NAPPilot(authorizer: { _ in true })
try NAPBindings.install(on: assistant, service: service, source: .ai)
precondition(NAPBindings.tools.count == 1 && NAPBindings.tools[0]["capabilityID"] as? String == "demo.echo")
let hidden = try? await assistant.execute("demo.local", input: [:])
precondition(hidden == nil)
