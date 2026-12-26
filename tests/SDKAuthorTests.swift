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
        let data = try JSONSerialization.data(withJSONObject: ["modules": catalog.inventory],
                                              options: [.sortedKeys])
        FileHandle.standardOutput.write(data)
    }
}
