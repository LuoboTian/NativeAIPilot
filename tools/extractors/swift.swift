import Foundation
import SwiftParser
import SwiftSyntax

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let source = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let tree = Parser.parse(source: source)
guard !tree.hasError else { fail("Invalid Swift syntax") }
let name = CommandLine.arguments[2]
let classes = tree.statements.compactMap { $0.item.as(ClassDeclSyntax.self) }.filter { $0.name.text == name }
guard classes.count == 1 else { fail("Expected one top-level service named \(name)") }
for member in classes[0].memberBlock.members {
    for trivia in member.leadingTrivia {
        guard case .docLineComment(let text) = trivia, text.hasPrefix("/// @NAP ") else { continue }
        guard let method = member.decl.as(FunctionDeclSyntax.self),
              method.name.text.hasPrefix("nap_"),
              method.signature.trimmedDescription.filter({ !$0.isWhitespace }) ==
                "(_input:[String:String],completion:@escapingNAPCompletion)",
              !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) })
        else { fail("Expected func nap_name(_ input: [String: String], completion: @escaping NAPCompletion)") }
        print("\(method.name.text.dropFirst(4))|\(text.dropFirst(9))")
    }
}
