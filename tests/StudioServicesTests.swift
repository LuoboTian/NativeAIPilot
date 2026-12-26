import Foundation
import NAPCore
import PilotAI

@main @MainActor
struct StudioServicesTests {
    static func main() async throws {
        for objc in [false, true] {
            var reads = 0
            var allowed = true
            let services = try StudioServices(objc: objc, authorize: { allowed }, didRead: { reads += 1 })
            let assistant = services.assistant
            assistant.timeout = 2
            func expect(_ text: String, _ code: NAPAIError.Code, review: NAPProposalReview? = nil) async {
                do {
                    _ = try await assistant.submit(text, review: review)
                    fatalError("Unexpected success")
                } catch let error as NSError {
                    precondition(error.domain == NAPAIErrorDomain && error.code == code.rawValue)
                    if code == .needsInput {
                        precondition(error.userInfo[NAPAIMissingFieldsKey] as? [String] == ["day"])
                    }
                }
            }
            func shortcut(_ day: String) async throws -> [String: String] {
                try await services.shortcut.execute("studio.hours", input: ["day": day])
            }
            let neverReview: NAPProposalReview = { _, _, _ in fatalError("Unexpected proposal") }
            await expect("工作室几点开门", .needsInput, review: neverReview)
            await expect("取消今天的查询", .unsupported, review: neverReview)
            await expect("模拟异常", .invalidReply, review: neverReview)
            await expect("今天几点开门", .cancelled) { _, _, decide in decide(false) }
            await expect("明天几点开门", .cancelled) { _, _, decide in
                assistant.invalidateSession()
                decide(true)
            }
            await expect("今天几点开门", .denied) { _, _, decide in
                allowed = false
                decide(true)
            }
            await expect("明天几点开门", .denied, review: neverReview)
            do {
                _ = try await shortcut("today")
                fatalError("Unauthorized shortcut")
            } catch let error as NSError {
                precondition(error.domain == NAPErrorDomain && error.code == NAPError.denied.rawValue)
            }
            allowed = true
            do {
                _ = try await shortcut("yesterday")
                fatalError("Invalid day")
            } catch let error as NSError {
                precondition(error.domain == NAPErrorDomain && error.code == NAPError.invalidInput.rawValue)
            }
            precondition(reads == 0)
            await expect("模拟服务失败", .executionFailed) { _, args, decide in
                precondition(args == ["day": "today"])
                decide(true)
            }
            precondition(reads == 1)
            for (day, text, hours) in [("today", "今天几点开门", "10:00–18:00"),
                                       ("tomorrow", "明天几点开门", "10:00–20:00")] {
                let direct = try await shortcut(day)
                let result = try await assistant.submit(text, review: { name, args, decide in
                    precondition(name == "studio.hours" && args == ["day": day])
                    decide(true)
                    decide(true)
                })
                precondition(result == ["hours": hours] && result == direct)
            }
            precondition(reads == 5)
            print("PASS", objc ? "Objective-C" : "Swift", "proposal, review, revocation, service failure and shortcut")
        }
    }
}
