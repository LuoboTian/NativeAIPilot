import Foundation
import SwiftParser
import SwiftSyntax

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: NativeAIPilot: \(message)\n".utf8))
    exit(1)
}

func identifier(_ name: String) -> Bool {
    name.range(of: #"\A[A-Za-z][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil
}

func fields(_ text: String, at location: String) -> [String] {
    let names = text.isEmpty ? [] : text.components(separatedBy: ",")
    guard Set(names).count == names.count, names.allSatisfy(identifier) else {
        fail("\(location): invalid or duplicate field in \(text)")
    }
    return names.sorted()
}

struct Action {
    let service, method, id, title: String
    let inputs, outputs, sources: [String]
    var name: String { id.replacingOccurrences(of: ".", with: "_") }

    init(service: String, method: FunctionDeclSyntax, directive: String, path: String) {
        let location = "\(path): \(service).\(method.name.text)"
        guard !method.modifiers.contains(where: { ["static", "class", "private", "fileprivate"].contains($0.name.text) }),
              method.signature.trimmedDescription.filter({ !$0.isWhitespace }) ==
                "(_input:[String:String],completion:@escapingNAPCompletion)" else {
            fail("\(location): expected visible instance func nap_name(_ input: [String: String], completion: @escaping NAPCompletion)")
        }
        self.init(service: service, method: method.name.text, directive: directive, path: path)
    }

    init(service: String, method: String, directive: String, path: String) {
        let location = "\(path): \(service).\(method)"
        let parts = directive.components(separatedBy: "|")
        guard parts.count == 5 else { fail("\(location): expected id|title|inputs|outputs|sources") }
        self.service = service
        self.method = method
        id = parts[0]
        title = parts[1]
        inputs = fields(parts[2], at: location)
        outputs = fields(parts[3], at: location)
        sources = fields(parts[4], at: location)
        guard identifier(service), method.hasPrefix("nap_"), identifier(String(method.dropFirst(4))) else {
            fail("\(location): expected a service identifier and nap_name method")
        }
        guard id.components(separatedBy: ".").allSatisfy(identifier),
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.rangeOfCharacter(from: .controlCharacters) == nil,
              sources.contains("app"), Set(sources).isSubset(of: ["app", "ai", "appIntent"]) else {
            fail("\(location): invalid ID, title or sources (app required)")
        }
    }

    var catalogEntry: [String: Any] {
        let properties = Dictionary(uniqueKeysWithValues: inputs.map { ($0, ["type": "string"]) })
        let schema: [String: Any] = ["type": "object", "properties": properties,
                                     "required": inputs, "additionalProperties": false]
        let definition: [String: Any] = ["name": name, "description": title, "inputSchema": schema]
        return ["capabilityID": id, "version": 1, "effect": "read", "definition": definition]
    }

    var registration: String {
        let entries = sources.map { "source == .\($0)" }.joined(separator: " || ")
        return """
                if \(entries) {
                    actions.append(NAPCapability(id: \(id.debugDescription), title: \(title.debugDescription),
                        inputKeys: \(inputs), outputKeys: \(outputs)) { input, finish in
                            service.\(method)(input, completion: finish)
                        })
                }
        """
    }

    var shortcut: String {
        let phrase = String(title.debugDescription.dropFirst())
        return """
                AppShortcut(intent: NAP_\(name)_Intent(), phrases: ["用\\(.applicationName)\(phrase)],
                            shortTitle: \(title.debugDescription), systemImageName: "app")
        """
    }

    var intent: String {
        let parameters = inputs.map { "    @Parameter(title: \"\($0)\") var field_\($0): String" }
        let fields = inputs.map { "\"\($0)\": field_\($0)" }.joined(separator: ", ")
        return """
        @available(iOS 16.0, macOS 13.0, *)
        struct NAP_\(name)_Intent: AppIntent {
            static var title: LocalizedStringResource = \(title.debugDescription)
            static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
        \(parameters.joined(separator: "\n"))
            func perform() async throws -> some IntentResult & ProvidesDialog {
                let summary = try await PilotIntentHost.run("\(id)", input: [\(fields.isEmpty ? ":" : fields)])
                return .result(dialog: "\\(summary)")
            }
        }
        """
    }
}

func extract(_ file: String) throws -> [Action] {
    let source = try String(contentsOfFile: file, encoding: .utf8)
    guard source.contains("/// @NAP") else { return [] }
    let tree = Parser.parse(source: source)
    guard !tree.hasError else { fail("\(file): invalid Swift syntax") }
    var result: [Action] = []
    for item in tree.statements {
        guard let type = item.item.as(ClassDeclSyntax.self) else { continue }
        for member in type.memberBlock.members {
            for piece in member.leadingTrivia {
                guard case .docLineComment(let comment) = piece, comment.hasPrefix("/// @NAP ") else { continue }
                guard let method = member.decl.as(FunctionDeclSyntax.self) else {
                    fail("\(file): place @NAP on an instance method")
                }
                result.append(Action(service: type.name.text, method: method,
                                     directive: String(comment.dropFirst(9)), path: file))
            }
        }
    }
    let count = tree.tokens(viewMode: .sourceAccurate).reduce(0) { sum, token in
        sum + token.leadingTrivia.filter {
            if case .docLineComment(let line) = $0 { return line.hasPrefix("/// @NAP") }
            return false
        }.count
    }
    guard count == result.count else { fail("\(file): expected /// @NAP on a top-level class's method") }
    return result
}

// Clang has already expanded NAP_CAPABILITY and evaluated the header's active branches.
// Keep the selector attached to its own method, never to another class or a parameter.
func extractObjC(_ file: String) throws -> [Action] {
    let service = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
    var active = false
    var declarations = 0
    var selector: String?
    var parameters: [String] = []
    var result: [Action] = []
    for row in try String(contentsOfFile: file, encoding: .utf8).components(separatedBy: "\n") {
        if row.hasPrefix("Dumping ") {
            active = row == "Dumping \(service):"
            selector = nil
            continue
        }
        guard active else { continue }
        if row.hasPrefix("ObjCInterfaceDecl ") { declarations += 1 }
        if row.hasPrefix("|-") || row.hasPrefix("`-") {
            selector = nil
            parameters = []
            if row.contains("ObjCMethodDecl "), row.hasSuffix(":completion: 'void'"),
               let match = row.range(of: " - nap_") {
                selector = String(row[match.lowerBound...].dropFirst(3).dropLast(":completion: 'void'".count))
            }
        } else if row.contains("ParmVarDecl "), let type = row.split(separator: "'").dropFirst().first {
            let base = String(type).replacingOccurrences(of: "_Nonnull", with: "")
                .replacingOccurrences(of: "__strong", with: "").trimmingCharacters(in: .whitespaces)
            parameters.append(base)
        } else if row.contains("AnnotateAttr "), let marker = row.range(of: "\"nap|") {
            guard let method = selector, parameters == ["NAPFields *", "NAPCompletion"], row.hasSuffix("\""),
                  row.hasPrefix("| |-") || row.hasPrefix("| `-") || row.hasPrefix("  |-") || row.hasPrefix("  `-")
            else { fail("\(service).h: expected - (void)nap_name:(NAPFields *)input completion:(NAPCompletion)finish") }
            let spec = String(row[marker.upperBound...].dropLast())
            result.append(Action(service: service, method: method, directive: spec, path: service + ".h"))
        }
    }
    guard declarations == 1, !result.isEmpty else {
        fail("\(service).h: expected one matching interface with NAP_CAPABILITY methods")
    }
    return result
}

func objcString(_ value: String) -> String {
    let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "?", with: "\\?")
    return "@\"\(escaped)\""
}

func objcArray(_ values: [String]) -> String {
    "@[" + values.map(objcString).joined(separator: ", ") + "]"
}

func objcHeader(_ actions: [Action], catalog: Data) -> String {
    var header = """
    // Generated by NativeAIPilot. Import the service headers before this file.
    #pragma once
    #import <NativeAIPilot/NAPCore.h>

    static inline NSArray<NSDictionary *> *NAPGeneratedAITools(void) {
        NSData *data = [\(objcString(String(decoding: catalog, as: UTF8.self))) dataUsingEncoding:NSUTF8StringEncoding];
        return [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] ?: @[];
    }

    """
    for service in Set(actions.map(\.service)).sorted() {
        header += """

        static inline BOOL NAPInstall\(service)(NAPPilot *pilot, \(service) *service, NSString *source, NSError **error) {
            if (!pilot || !service || ![@[@"app", @"ai", @"appIntent"] containsObject:source]) {
                if (error) *error = [NSError errorWithDomain:NAPErrorDomain code:NAPErrorInvalidDeclaration userInfo:nil];
                return NO;
            }
            NSMutableArray *actions = [NSMutableArray array];

        """
        for action in actions where action.service == service {
            header += """
                if ([\(objcArray(action.sources)) containsObject:source]) {
                    [actions addObject:[[NAPCapability alloc] initWithID:\(objcString(action.id)) title:\(objcString(action.title))
                        inputKeys:\(objcArray(action.inputs)) outputKeys:\(objcArray(action.outputs))
                        handler:^(NAPFields *input, NAPCompletion finish) {
                            [service \(action.method):input completion:finish];
                        }]];
                }

            """
        }
        header += """
            return [pilot registerCapabilities:actions error:error];
        }

        """
    }
    return header
}

let output = CommandLine.arguments[1]
let objc = CommandLine.arguments.dropFirst(2).first == "--objc"
let actions = try CommandLine.arguments.dropFirst(objc ? 3 : 2).flatMap(objc ? extractObjC : extract).sorted { $0.id < $1.id }
guard !actions.isEmpty else { fail("no /// @NAP declarations found in the target") }
var names: [String: String] = [:]
var methods = Set<String>()
for action in actions {
    if let other = names.updateValue(action.id, forKey: action.name) {
        fail("colliding capability IDs: \(other) and \(action.id)")
    }
    guard methods.insert("\(action.service).\(action.method)").inserted else {
        fail("duplicate binding: \(action.service).\(action.method)")
    }
}

let catalog = actions.filter { $0.sources.contains("ai") }.map(\.catalogEntry)
let json = try JSONSerialization.data(withJSONObject: catalog, options: [.sortedKeys])
if objc {
    try objcHeader(actions, catalog: json).write(toFile: output, atomically: true, encoding: .utf8)
    exit(0)
}
let literal = String(decoding: json, as: UTF8.self).debugDescription
var code = """
// Generated by NAPPlugin. Do not edit.
import Foundation
import NAPCore

enum NAPBindings {
    enum Source { case app, ai, appIntent }

    static var tools: [[AnyHashable: Any]] {
        let json = Data(\(literal).utf8)
        return (try? JSONSerialization.jsonObject(with: json)) as? [[AnyHashable: Any]] ?? []
    }

"""
for service in Set(actions.map(\.service)).sorted() {
    let registrations = actions.filter { $0.service == service }.map(\.registration).joined(separator: "\n")
    code += """

        static func install(on pilot: NAPPilot, service: \(service), source: Source = .app) throws {
            var actions: [NAPCapability] = []
    \(registrations)
            try pilot.registerCapabilities(actions)
        }

    """
}
code += "}\n"
let intents = actions.filter { $0.sources.contains("appIntent") }
if !intents.isEmpty {
    code += """

    import AppIntents

    \(intents.map(\.intent).joined(separator: "\n\n"))

    @available(iOS 16.0, macOS 13.0, *)
    struct NAPShortcuts: AppShortcutsProvider {
        static var appShortcuts: [AppShortcut] {
    \(intents.map(\.shortcut).joined(separator: "\n"))
        }
    }

    """
}
if (try? String(contentsOfFile: output, encoding: .utf8)) != code {
    try code.write(toFile: output, atomically: true, encoding: .utf8)
}
