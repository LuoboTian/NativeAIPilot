import Foundation
@testable import PilotDebug

/// Validate a modules.list envelope and compare its public surface to a pinned baseline.
/// Reuse PilotModules for graph, identifier, sensitive field, and size policies.
@main @MainActor
struct SDKCheck {
    enum Invalid: Error { case catalog }
    typealias Catalog = [String: PilotModule]
    private static let root = NSObject()

    static func load(_ path: String) throws -> PilotModules {
        let input = path == "-" ? FileHandle.standardInput :
            try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { if path != "-" { try? input.close() } }
        var data = Data()
        while let bytes = try input.read(upToCount: 65536), !bytes.isEmpty {
            guard data.count + bytes.count <= 1_048_576 else { throw Invalid.catalog }
            data.append(bytes)
        }
        guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(response.keys).isSubset(of: ["modules", "sessionId", "requestId", "version"]),
              let rows = response["modules"] as? [[String: Any]] else { throw Invalid.catalog }
        let modules = try rows.map { row -> PilotModule in
            guard row.count == 4, let id = row["id"] as? String,
                  let version = row["version"] as? String,
                  let edges = row["dependencies"] as? [String],
                  let fields = row["fields"] as? [String],
                  fields.count == Set(fields).count else { throw Invalid.catalog }
            return PilotModule(id: id, version: version, dependencies: edges,
                               object: root, fields: Set(fields))
        }
        return try PilotModules(modules, allowing: Set(modules.map(\.id)))
    }

    /// Version labels are exact pins, including for each dependency. No implied semver policy.
    static func diff(_ old: Catalog, _ new: Catalog) -> [[String: String]] {
        var changes = [[String: String]]()
        for id in Set(old.keys).union(new.keys).sorted() {
            guard let a = old[id], let b = new[id] else {
                changes.append(["module": id, "change": old[id] == nil ? "moduleAdded" : "moduleRemoved"])
                continue
            }
            if a.version != b.version {
                changes.append(["module": id, "change": "version", "from": a.version, "to": b.version])
            }
            for (kind, before, after) in [("field", a.fields, b.fields),
                                          ("dependency", Set(a.dependencies), Set(b.dependencies))] {
                for name in before.symmetricDifference(after).sorted() {
                    let change = kind + (before.contains(name) ? "Removed" : "Added")
                    changes.append(["module": id, "change": change, "name": name])
                }
            }
        }
        return changes
    }

    static func emit(_ value: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }

    static func main() {
        let args = CommandLine.arguments
        guard args.count == 2 || (args.count == 4 && args[1] == "--baseline" && args[2] != "-") else {
            FileHandle.standardError.write(Data("Usage: nap-sdk-check [--baseline FILE] CATALOG|-\n".utf8))
            exit(2)
        }
        do {
            let current = try load(args.last!)
            if args.count == 2 {
                try emit(["modules": current.inventory])
                return
            }
            let reference = try load(args[2])
            let changes = diff(reference.visible, current.visible)
            try emit(["changes": changes, "matched": changes.isEmpty])
            if !changes.isEmpty { exit(1) }
        } catch {
            // Never echo an unvalidated catalog or transport envelope.
            print(#"{"error":"invalidCatalog"}"#)
            exit(2)
        }
    }
}
