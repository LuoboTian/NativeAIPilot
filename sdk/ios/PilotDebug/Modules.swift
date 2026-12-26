#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA)
import Foundation

/// A declaration owned by one SDK adapter. The app keeps its test object alive.
@MainActor @objc(NAPPilotModule)
public final class PilotModule: NSObject {
    let id: String
    let version: String
    let dependencies: [String]
    let fields: Set<String>
    weak var object: AnyObject?

    @objc(initWithID:version:dependencies:object:fields:)
    public init(id: String, version: String, dependencies: [String] = [],
                object: AnyObject, fields: Set<String>) {
        self.id = id
        self.version = version
        self.dependencies = dependencies
        self.fields = fields
        self.object = object
    }
}

/// A session-scoped catalog. Validate the complete graph before exposing any
/// roots. Never mention a hidden module in the dependencies of a visible one.
@MainActor @objc(NAPPilotModules)
public final class PilotModules: NSObject {
    public enum Failure: Error {
        case invalidDeclaration, duplicateID, unknownModule, dependencyCycle, limitExceeded
    }

    let visible: [String: PilotModule]
    let inventory: [[String: Any]]

    @objc(initWithModules:allowing:error:)
    public init(_ modules: [PilotModule], allowing: Set<String>) throws {
        guard (1...128).contains(modules.count),
              modules.reduce(0, { $0 + $1.fields.count }) <= 512 else { throw Failure.limitExceeded }
        var all = [String: PilotModule]()
        for module in modules {
            guard Self.identifier(module.id), module.object != nil,
                  Self.version(module.version), module.dependencies.count <= 16,
                  Set(module.dependencies).count == module.dependencies.count,
                  (1...32).contains(module.fields.count),
                  module.fields.allSatisfy({ Self.validPath($0, id: module.id) }) else {
                throw Failure.invalidDeclaration
            }
            guard all.updateValue(module, forKey: module.id) == nil else { throw Failure.duplicateID }
        }
        guard allowing.isSubset(of: all.keys) else { throw Failure.unknownModule }
        var visiting = Set<String>(), done = Set<String>()
        func visit(_ id: String) throws {
            if done.contains(id) { return }
            guard let module = all[id] else { throw Failure.unknownModule }
            guard visiting.insert(id).inserted else { throw Failure.dependencyCycle }
            for dep in module.dependencies { try visit(dep) }
            visiting.remove(id)
            done.insert(id)
        }
        for id in all.keys { try visit(id) }
        visible = all.filter { allowing.contains($0.key) }
        inventory = visible.values.sorted { $0.id < $1.id }.map {
            ["id": $0.id, "version": $0.version,
             "dependencies": $0.dependencies.filter(allowing.contains).sorted(),
             "fields": $0.fields.sorted()]
        }
        guard try JSONSerialization.data(withJSONObject: inventory).count <= 196608 else {
            throw Failure.limitExceeded
        }
    }

    private static func identifier(_ name: String) -> Bool {
        name.utf8.allSatisfy { $0 < 128 } && PilotField.permittedName(name)
    }

    private static func version(_ value: String) -> Bool {
        (1...32).contains(value.utf8.count) && value.utf8.allSatisfy { $0 < 128 } &&
            value.first?.isNumber == true &&
            value.allSatisfy { $0.isLetter || $0.isNumber || ".-+".contains($0) }
    }

    private static func validPath(_ path: String, id: String) -> Bool {
        let parts = path.split(separator: ".", omittingEmptySubsequences: false)
        return id.utf8.count + 1 + path.utf8.count <= 128 && parts.count <= 6 &&
            parts.allSatisfy { identifier(String($0)) }
    }
}

enum PilotField {
    private static let sensitive = ["password", "passwd", "token", "secret", "credential", "cookie",
                                     "authorization", "apikey", "privatekey", "email", "phone",
                                     "sessionid", "passcode", "bearer", "creditcard", "keychain"]

    static func validSegment(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 64 && !name.hasPrefix("_") &&
            name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    static func permittedName(_ name: String) -> Bool {
        guard validSegment(name) else { return false }
        let normalized = name.lowercased().filter(\.isLetter)
        return !sensitive.contains(where: normalized.contains)
    }
}
#endif
