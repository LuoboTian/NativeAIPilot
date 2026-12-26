import Foundation
@testable import PilotDebug

@main @MainActor
struct SDKAuthorTests {
    static func main() throws {
        let search = SearchMetrics()
        let index = NAPIndexMetrics()
        search.queries = 1
        index.documents = 12
        defer { withExtendedLifetime((search, index)) {} }

        // Exercise each standalone adapter and the combined dependency graph.
        let swift = try PilotModules([search.module()], allowing: ["search"])
        let objc = try PilotModules([NAPIndexDeclaration(index) as! PilotModule], allowing: ["index"])
        let fields = Set(Mirror(reflecting: search).children.compactMap(\.label))
        precondition(swift.visible["search"]!.fields.isSubset(of: fields))
        for name in objc.visible["index"]!.fields {
            precondition(class_getProperty(NAPIndexMetrics.self, name) != nil)
        }
        let catalog = try PilotModules([search.module(dependencies: ["index"]), NAPIndexDeclaration(index) as! PilotModule],
                                       allowing: ["search", "index"])
        precondition(catalog.visible["search"]?.object === search)
        precondition(catalog.visible["index"]?.object === index)
        for root: AnyObject in [search, index] {
            let unsafe = PilotModule(id: "unsafe", version: "1", object: root,
                                     fields: ["nested.access_token"])
            do {
                _ = try PilotModules([unsafe], allowing: ["unsafe"])
                fatalError("sensitive field accepted")
            } catch PilotModules.Failure.invalidDeclaration {}
        }
        var output: [String: Any] = ["modules": catalog.inventory]
        if CommandLine.arguments.dropFirst().first == "--contract" {
            // Native smoke test for just the two templates. Full PilotRuntimeObject
            // discovery runs on the iPhone, not in this Mac-only test target.
            var swiftTypes = [String: String]()
            for member in Mirror(reflecting: search).children {
                guard let field = member.label, swift.visible["search"]!.fields.contains(field) else { continue }
                if type(of: member.value) == Bool.self { swiftTypes[field] = "boolean" }
                if type(of: member.value) == Int.self { swiftTypes[field] = "number" }
            }
            guard let property = class_getProperty(NAPIndexMetrics.self, "documents"),
                  let type = property_copyAttributeValue(property, "T")
            else { fatalError("Missing documents property") }
            defer { free(type) }
            precondition(String(cString: type) == "q")
            output["objects"] = ["index": ["documents": "number"], "search": swiftTypes]
            output["schemaVersion"] = 1
        }
        let data = try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])
        FileHandle.standardOutput.write(data)
    }
}
