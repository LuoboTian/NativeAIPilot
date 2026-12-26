import Foundation
import NAPCore
import PilotAI

private final class StudioProvider: NSObject, NAPModelProvider {
    func propose(forText text: String, tools: [[AnyHashable: Any]],
                 reply: @escaping NAPModelReply) -> (() -> Void)? {
        guard let tool = tools.first?["name"] as? String, tool == "studio_hours" else {
            reply(["kind": "unsupported"])
            return nil
        }
        switch text {
        case "工作室几点开门":
            reply(["kind": "clarify", "tool": tool, "missing": ["day"]])
        case "今天几点开门", "明天几点开门", "模拟异常", "模拟服务失败":
            let day = text == "模拟异常" ? "other" : (text == "明天几点开门" ? "tomorrow" : "today")
            reply(["kind": "call", "tool": tool, "arguments": ["day": day]])
        default:
            reply(["kind": "unsupported"])
        }
        return nil
    }
}

@MainActor final class StudioServices {
    let assistant: NAPAssistant
    let shortcut: NAPPilot

    init(objc: Bool, authorize: @escaping () -> Bool, didRead: @escaping () -> Void) throws {
        if objc {
            let services = try StudioOC(authorize: authorize, didRead: didRead)
            assistant = services.assistant
            shortcut = services.shortcut
            return
        }

        let id = "studio.hours"
        let allowed: NAPAuthorizer = { $0 == id && authorize() }
        func registry(simulateFailure: @escaping () -> Bool) throws -> NAPPilot {
            let pilot = NAPPilot(authorizer: allowed)
            let capability = NAPCapability(id: id, title: "工作室营业时间",
                                           inputKeys: ["day"], outputKeys: ["hours"]) { input, finish in
                let schedule = ["today": "10:00–18:00", "tomorrow": "10:00–20:00"]
                guard let day = input["day"], let hours = schedule[day] else {
                    finish(nil, NSError(domain: NAPErrorDomain, code: NAPError.invalidInput.rawValue))
                    return
                }
                let fail = simulateFailure()
                didRead()
                guard !fail else {
                    finish(nil, NSError(domain: "studio.demo", code: 1))
                    return
                }
                finish(["hours": hours], nil)
            }
            try pilot.registerCapabilities([capability])
            return pilot
        }

        shortcut = try registry { false }
        // Only the AI registry sees the local fault flag. The assistant rechecks
        // the original text on the main thread immediately before dispatch.
        var fail = false
        let ai = try registry { fail }
        assistant = NAPAssistant(pilot: ai, tools: StudioTools(), policy: { name in
            allowed(name) ? ["day": ["today", "tomorrow"]] : nil
        }, validate: { text, name, arguments in
            guard name == id else { return false }
            fail = text == "模拟服务失败"
            switch arguments["day"] {
            case "today": return text == "今天几点开门" || fail
            case "tomorrow": return text == "明天几点开门"
            default: return false
            }
        }, provider: StudioProvider())
    }
}
