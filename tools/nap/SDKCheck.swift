import Foundation
@testable import PilotDebug

/// Validate a modules.list envelope and compare its public surface to a pinned baseline.
/// Reuse PilotModules for graph, identifier, sensitive field, and size policies.
@main @MainActor
struct SDKCheck {
    enum Invalid: String, Error {
        case invalidCatalog, invalidContract, unsupportedSchema, sessionMismatch
        case unavailable, incompleteObservation, unknownType
    }
    struct Contract {
        let catalog: PilotModules
        let objects: [String: [String: String]]
    }
    typealias Catalog = [String: PilotModule]
    private static let root = NSObject()

    static func load(_ path: String) throws -> [String: Any] {
        let input = path == "-" ? FileHandle.standardInput :
            try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { if path != "-" { try? input.close() } }
        var data = Data()
        while let bytes = try input.read(upToCount: 65536), !bytes.isEmpty {
            guard data.count + bytes.count <= 1_048_576 else { throw Invalid.invalidCatalog }
            data.append(bytes)
        }
        guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw Invalid.invalidCatalog }
        return response
    }

    static func catalog(_ response: [String: Any]) throws -> PilotModules {
        guard Set(response.keys).isSubset(of: ["modules", "sessionId", "requestId", "version"]),
              let rows = response["modules"] as? [[String: Any]] else { throw Invalid.invalidCatalog }
        let modules = try rows.map { row -> PilotModule in
            guard row.count == 4, let id = row["id"] as? String,
                  let version = row["version"] as? String,
                  let edges = row["dependencies"] as? [String],
                  let fields = row["fields"] as? [String],
                  fields.count == Set(fields).count else { throw Invalid.invalidCatalog }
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

    private static func versionOne(_ input: Any?) -> Bool {
        guard let number = input as? NSNumber else { return false }
        return CFGetTypeID(number) != CFBooleanGetTypeID() && !CFNumberIsFloatType(number) && number == 1
    }

    /// Accept either a reviewed schema v1 contract or two intact replies from one session.
    /// Reject extra values, partial discovery and fields outside the module allowlist.
    static func contract(_ input: [String: Any], baseline: Bool = false) throws -> Contract {
        let declarations: PilotModules
        let observed: Any?
        if let schema = input["schemaVersion"] {
            guard versionOne(schema) else { throw Invalid.unsupportedSchema }
            guard Set(input.keys) == ["schemaVersion", "modules", "objects"],
                  let modules = input["modules"] else { throw Invalid.invalidContract }
            declarations = try catalog(["modules": modules])
            observed = input["objects"]
        } else {
            guard !baseline, Set(input.keys) == ["catalog", "runtime"],
                  let declared = input["catalog"] as? [String: Any],
                  let runtime = input["runtime"] as? [String: Any] else { throw Invalid.invalidContract }
            guard declared["error"] == nil, runtime["error"] == nil else { throw Invalid.unavailable }
            guard let sid = declared["sessionId"] as? String, !sid.isEmpty,
                  sid.utf8.allSatisfy({ (33...126).contains($0) }),
                  runtime["sessionId"] as? String == sid else { throw Invalid.sessionMismatch }
            guard versionOne(declared["version"]), versionOne(runtime["version"])
            else { throw Invalid.unsupportedSchema }
            guard runtime["limited"] == nil else { throw Invalid.incompleteObservation }
            guard Set(runtime.keys).isSubset(of: ["objects", "version", "requestId", "sessionId"])
            else { throw Invalid.invalidContract }
            declarations = try catalog(declared)
            observed = runtime["objects"]
        }
        guard let objects = observed as? [String: [String: String]],
              Set(objects.keys) == Set(declarations.visible.keys)
        else { throw Invalid.incompleteObservation }
        for (id, module) in declarations.visible {
            let version = module.version.replacingOccurrences(of: ".", with: "-").replacingOccurrences(of: "+", with: "-")
            guard PilotField.permittedName(version) else { throw Invalid.invalidContract }
            guard let types = objects[id], Set(types.keys) == module.fields
            else { throw Invalid.incompleteObservation }
            guard types.values.allSatisfy({ ["boolean", "number", "string", "enum"].contains($0) })
            else { throw Invalid.unknownType }
        }
        return Contract(catalog: declarations, objects: objects)
    }

    /// Positions in the sorted baseline identify removals without publishing names
    /// that the new session may no longer be allowed to list.
    static func report(_ before: Contract, _ after: Contract) throws -> Int32 {
        let old = before.catalog.visible, new = after.catalog.visible
        var changes = diff(old, new)
        let previousIDs = old.keys.sorted()
        for id in previousIDs {
            guard let previous = before.objects[id], let current = after.objects[id] else { continue }
            for field in previous.keys.sorted() {
                if let a = previous[field], let b = current[field], a != b {
                    changes.append(["module": id, "change": "fieldType", "name": field, "from": a, "to": b])
                }
            }
        }
        var risk = "compatible"
        for i in changes.indices {
            guard let id = changes[i]["module"] else { throw Invalid.invalidContract }
            let severity: String, action: String
            switch changes[i]["change"] {
            case "moduleRemoved":
                guard let position = previousIDs.firstIndex(of: id) else { throw Invalid.invalidContract }
                changes[i]["module"] = nil
                changes[i]["baselineModule"] = String(position + 1)
                severity = "breaking"
                action = "Check module visibility, then restore the adapter or migrate its clients."
            case "fieldRemoved", "dependencyRemoved":
                let field = changes[i]["change"] == "fieldRemoved"
                guard let previous = old[id], let name = changes[i].removeValue(forKey: "name") else {
                    throw Invalid.invalidContract
                }
                let names = field ? previous.fields.sorted() : previous.dependencies.sorted()
                guard let position = names.firstIndex(of: name) else { throw Invalid.invalidContract }
                changes[i]["baselineMember"] = String(position + 1)
                severity = field ? "breaking" : "review"
                action = field ? "Check field visibility and update selectors or restore the field."
                               : "Check dependency visibility and rerun downstream diagnostics."
            case "fieldType":
                severity = "breaking"
                action = "Restore the original type or migrate consumers and typed assertions."
            case "dependencyAdded":
                severity = "review"
                action = "Verify dependency availability and retest module initialization."
            case "version":
                severity = "review"
                action = "Review the release and rerun dependent SDK tests before renewing the pin."
            case "moduleAdded", "fieldAdded":
                severity = "compatible"
                action = "Review the new allowlist before updating the baseline."
            default:
                throw Invalid.invalidContract
            }
            changes[i]["severity"] = severity
            changes[i]["action"] = action
            if severity == "breaking" || risk == "compatible" { risk = severity }
        }
        try emit(["compatibility": risk, "matched": changes.isEmpty, "changes": changes])
        return risk == "compatible" ? 0 : 1
    }

    static func emit(_ value: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }

    static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        let typed = args.first == "--contract"
        if typed { args.removeFirst() }
        guard args.count == 1 || (args.count == 3 && args[0] == "--baseline" && args[1] != "-") else {
            FileHandle.standardError.write(Data("Usage: nap-sdk-check [--contract] [--baseline FILE] CATALOG|-\n".utf8))
            exit(2)
        }
        do {
            let input = try load(args.last!)
            if typed {
                let current = try contract(input)
                if args.count == 1 {
                    try emit(["schemaVersion": 1, "modules": current.catalog.inventory, "objects": current.objects])
                } else {
                    let reference = try contract(load(args[1]), baseline: true)
                    exit(try report(reference, current))
                }
                return
            }
            let current = try catalog(input)
            if args.count == 1 {
                try emit(["modules": current.inventory])
                return
            }
            let reference = try catalog(load(args[1]))
            let changes = diff(reference.visible, current.visible)
            try emit(["changes": changes, "matched": changes.isEmpty])
            if !changes.isEmpty { exit(1) }
        } catch {
            // Never echo an unvalidated catalog or transport envelope.
            let code = typed ? (error as? Invalid ?? .invalidContract) : .invalidCatalog
            try? emit(["error": code.rawValue])
            exit(2)
        }
    }
}
