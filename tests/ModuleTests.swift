import Foundation

@main
@MainActor struct ModuleTests {
    static func main() throws {
        let root = NSObject()
        func item(_ id: String, _ dependencies: [String] = [], fields: Set<String> = ["count"],
                  version: String = "1.0.0") -> PilotModule {
            PilotModule(id: id, version: version, dependencies: dependencies, object: root, fields: fields)
        }
        func reject(_ modules: [PilotModule], _ expected: PilotModules.Failure, allow: Set<String> = []) {
            do {
                _ = try PilotModules(modules, allowing: allow)
                fatalError("expected rejection")
            } catch let error as PilotModules.Failure { precondition(error == expected) }
            catch { fatalError("unexpected error") }
        }
        let declarations = [item("player", ["feed"]), item("feed", ["cache"]), item("cache")]
        let visible = try PilotModules(declarations, allowing: ["feed", "player"])
        precondition(visible.inventory.map { $0["id"] as? String } == ["feed", "player"])
        precondition((visible.inventory[0]["dependencies"] as? [String]) == [])
        precondition((visible.inventory[1]["dependencies"] as? [String]) == ["feed"])
        let empty = try PilotModules(declarations, allowing: [])
        precondition(empty.inventory.isEmpty && empty.visible.isEmpty)
        reject([item("a"), item("a")], .duplicateID)
        reject([item("a", ["b"])], .unknownModule)
        reject([item("a")], .unknownModule, allow: ["typo"])
        reject([item("a", ["b"]), item("b", ["a"])], .dependencyCycle)
        reject([item("a", ["a"])], .dependencyCycle)
        reject([item("a.b")], .invalidDeclaration)
        reject([item("a", fields: [])], .invalidDeclaration)
        reject([item("a", fields: ["key..count"])], .invalidDeclaration)
        reject([item("a", fields: ["nested.access_token"])], .invalidDeclaration)
        reject([item("a", version: "1\n2")], .invalidDeclaration)
        reject([item("a", ["b", "b"]), item("b")], .invalidDeclaration)
        var ephemeral: NSObject? = NSObject()
        let weakModule = PilotModule(id: "weak", version: "1", object: ephemeral!, fields: ["count"])
        ephemeral = nil
        reject([weakModule], .invalidDeclaration)
        let chain = (0..<128).map { i in item("m\(i)", i == 0 ? [] : ["m\(i - 1)"]) }
        let many = try PilotModules(chain, allowing: Set(chain.map(\.id)))
        precondition(many.inventory.count == 128)
        reject(chain + [item("extra")], .limitExceeded)
        print("PASS module validation, visibility, redacted edges, weak roots, 128-module graph and limits")
    }
}
