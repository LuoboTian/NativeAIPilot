#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA) && os(iOS)
import Foundation
import ObjectiveC
import PilotDebugRuntime

/// Register a dedicated, safe test model. Without an allowlist even private stored
/// properties can be visible. Allowed names always refer to exact leaf paths.
@MainActor public struct PilotRuntimeObject {
    private let root: () -> Any?
    private let allowed: Set<String>?

    public init(_ object: AnyObject, allowed: Set<String>? = nil) {
        self.init(allowed: allowed) { [weak object] in object }
    }

    /// Re-evaluate struct roots, computed values or property wrappers for each request.
    public init(allowed: Set<String>? = nil, value: @escaping () -> Any?) {
        self.root = value
        self.allowed = allowed
    }

    private func discover() -> Discovery? {
        guard let value = root() else { return nil }
        var result = Discovery(allowed: allowed)
        result.visit(value, path: "", depth: 0)
        return result
    }

    static func inspect(_ roots: [String: Self]) -> [String: Any] {
        var objects = [String: [String: String]](), limited = [String]()
        for (id, root) in roots {
            guard let result = root.discover() else { continue }
            objects[id] = result.fields.mapValues(\.type)
            if result.limited { limited.append(id) }
        }
        var response: [String: Any] = ["objects": objects]
        if !limited.isEmpty { response["limited"] = limited.sorted() }
        guard let data = try? JSONSerialization.data(withJSONObject: response), data.count <= 196608
        else { return ["error": "inventoryTooLarge"] }
        return response
    }

    func read(_ name: String) -> [String: Any] {
        guard let field = discover()?.fields[name] else { return ["error": "unavailableProperty"] }
        guard let value = field.read() else { return ["error": "invalidValue"] }
        return ["value": value]
    }

    /// A partial observation must not look like successful removal of a field.
    static func capture(_ roots: [String: Self]) throws -> Data {
        var state = [String: Any]()
        for (id, root) in roots {
            guard Discovery.validSegment(id), let result = root.discover(), !result.limited
            else { throw ObservationError.invalidState }
            for (name, field) in result.fields {
                guard let value = field.read() else { throw ObservationError.invalidState }
                state[id + "." + name] = value
            }
        }
        let data = try JSONSerialization.data(withJSONObject: state)
        guard data.count <= 32768 else { throw ObservationError.invalidState }
        return data
    }
}

private enum ObservationError: Error { case invalidState }

private struct Field {
    let type: String
    let get: () -> Any?

    func read() -> Any? {
        guard let value = get(), JSONSerialization.isValidJSONObject([value]),
              let data = try? JSONSerialization.data(withJSONObject: [value]),
              data.count <= 16384 else { return nil }
        return value
    }
}

// Avoid casting an arbitrary Swift collection to NSArray/NSDictionary, which
// can eagerly bridge the whole graph before we can apply the traversal budget.
private protocol IndexedValues {
    var count: Int { get }
    func element(at index: Int) -> Any
}
extension Array: IndexedValues {
    fileprivate func element(at index: Int) -> Any { self[index] }
}

private protocol NamedValues {
    var count: Int { get }
    func sortedKeys() -> [String]
    func element(for key: String) -> Any?
}
extension Dictionary: NamedValues where Key == String {
    fileprivate func sortedKeys() -> [String] { keys.sorted() }
    fileprivate func element(for key: String) -> Any? { self[key] }
}

private struct Discovery {
    let allowed: Set<String>?
    var fields = [String: Field]()
    var limited = false
    var visited = 0
    var ancestors = Set<ObjectIdentifier>()

    private static let sensitive = ["password", "passwd", "token", "secret", "credential", "cookie",
                                     "authorization", "apikey", "privatekey", "email", "phone",
                                     "sessionid", "passcode", "bearer", "creditcard", "keychain"]

    static func validSegment(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 64 && !name.hasPrefix("_") &&
            name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    private static func permittedName(_ name: String) -> Bool {
        guard validSegment(name) else { return false }
        let normalized = name.lowercased().filter(\.isLetter)
        return !sensitive.contains(where: normalized.contains)
    }

    private func child(_ name: String, of parent: String) -> String? {
        guard Self.permittedName(name) else { return nil }
        let path = parent.isEmpty ? name : parent + "." + name
        if let allowed, !allowed.contains(path), !allowed.contains(where: { $0.hasPrefix(path + ".") }) {
            return nil
        }
        return path
    }

    private mutating func add(_ path: String, _ type: String, get: @escaping () -> Any?) {
        guard !path.isEmpty, allowed?.contains(path) != false, fields[path] == nil else { return }
        guard fields.count < 128 else { limited = true; return }
        fields[path] = Field(type: type, get: get)
    }

    mutating func visit(_ value: Any, path: String, depth: Int) {
        guard depth <= 6, visited < 512 else { limited = true; return }
        visited += 1
        let kind = Swift.type(of: value)
        if kind == String.self || kind is NSString.Type {
            add(path, "string") { value }
        } else if kind == Bool.self {
            add(path, "boolean") { value }
        } else if kind is NSNumber.Type, let number = value as? NSNumber {
            add(path, CFGetTypeID(number) == CFBooleanGetTypeID() ? "boolean" : "number") { number }
        } else if value is any BinaryInteger || value is Float || value is Double {
            add(path, "number") { value }
        } else if kind == NSNull.self {
            add(path, "null") { NSNull() }
        } else if kind is NSArray.Type || kind is NSDictionary.Type {
            foundationCollection(value as AnyObject, path: path, depth: depth)
        } else if let array = value as? IndexedValues {
            if array.count > 32 { limited = true }
            for index in 0..<min(array.count, 32) {
                if let key = child(String(index), of: path) {
                    visit(array.element(at: index), path: key, depth: depth + 1)
                }
            }
        } else if let dictionary = value as? NamedValues {
            guard dictionary.count <= 32 else { limited = true; return }
            for key in dictionary.sortedKeys() {
                if let next = child(key, of: path), let item = dictionary.element(for: key) {
                    visit(item, path: next, depth: depth + 1)
                }
            }
        } else {
            reflect(value, path: path, depth: depth)
        }
    }

    // Fetch one object at a time. Bridging an entire mutable Foundation
    // collection to Swift can recurse through cycles before the budget applies.
    private mutating func foundationCollection(_ object: AnyObject, path: String, depth: Int) {
        let id = ObjectIdentifier(object)
        guard ancestors.insert(id).inserted else { return }
        defer { ancestors.remove(id) }
        if let array = object as? NSArray {
            if array.count > 32 { limited = true }
            for index in 0..<min(array.count, 32) {
                guard let key = child(String(index), of: path),
                      let raw = CFArrayGetValueAtIndex(array, index) else { continue }
                visit(Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue(),
                      path: key, depth: depth + 1)
            }
        } else if let dictionary = object as? NSDictionary {
            guard dictionary.count <= 32 else { limited = true; return }
            for key in dictionary.allKeys.compactMap({ $0 as? String }).sorted() {
                guard let next = child(key, of: path) else { continue }
                let name = key as NSString
                withExtendedLifetime(name) {
                    guard let raw = CFDictionaryGetValue(dictionary, Unmanaged.passUnretained(name).toOpaque())
                    else { return }
                    visit(Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue(),
                          path: next, depth: depth + 1)
                }
            }
        }
    }

    private mutating func reflect(_ value: Any, path: String, depth: Int) {
        let mirror = Mirror(reflecting: value)
        switch mirror.displayStyle {
        case .optional:
            if let wrapped = mirror.children.first {
                visit(wrapped.value, path: path, depth: depth)
            } else {
                add(path, "null") { NSNull() }
            }
        case .enum:
            if let payload = mirror.children.first, let label = payload.label {
                guard Self.permittedName(label) else { return }
                add(path, "enum") { label }
                if let key = child("value", of: path) {
                    visit(payload.value, path: key, depth: depth + 1)
                }
            } else if !(value is CustomStringConvertible || value is CustomDebugStringConvertible) {
                add(path, "enum") { String(describing: value) }
            }
        case .class:
            let object = value as AnyObject
            let id = ObjectIdentifier(object)
            guard ancestors.insert(id).inserted else { return }
            defer { ancestors.remove(id) }
            if let model = object as? NSObject {
                guard !Bundle(for: type(of: model)).bundlePath.hasPrefix("/System/") else { return }
                guard depth < 6 else { limited = true; return }
                objcFields(model, path: path)
            }
            storedFields(mirror, path: path, depth: depth)
        case .struct, .tuple:
            storedFields(mirror, path: path, depth: depth)
        default:
            break
        }
    }

    private mutating func storedFields(_ mirror: Mirror, path: String, depth: Int) {
        var current: Mirror? = mirror
        while let level = current {
            for (index, field) in level.children.enumerated() {
                guard visited < 512 else { limited = true; return }
                guard let name = field.label else { continue }
                let label = level.displayStyle == .tuple && name.hasPrefix(".") ? String(index) : name
                guard let key = child(label, of: path), fields[key] == nil else { continue }
                visit(field.value, path: key, depth: depth + 1)
            }
            current = level.superclassMirror
        }
    }

    // Prefer declared Objective-C properties to their Swift storage. Discovery
    // records a delayed getter so inspecting the model never invokes that getter.
    private mutating func objcFields(_ object: NSObject, path: String) {
        var cls: AnyClass? = type(of: object)
        while let type = cls, type != NSObject.self, !Bundle(for: type).bundlePath.hasPrefix("/System/") {
            var count: UInt32 = 0
            let list = class_copyPropertyList(type, &count)
            defer { free(list) }
            if let list {
                for index in 0..<Int(count) {
                    let name = String(cString: property_getName(list[index]))
                    guard let key = child(name, of: path),
                          let kind = NAPDebugPropertyType(object, name) else { continue }
                    add(key, kind) { NAPDebugPropertyValue(object, name) }
                }
            }
            cls = class_getSuperclass(type)
        }
    }
}
#endif
