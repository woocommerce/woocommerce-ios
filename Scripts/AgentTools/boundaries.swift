import Foundation
import SwiftParser
import SwiftSyntax

final class Boundaries: SyntaxVisitor {
    var imports: [String] = []
    var xctest = false

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        let path = node.path.map { $0.name.text.replacingOccurrences(of: "`", with: "") }
        if let module = path.first, ["Networking", "Storage"].contains(module) {
            imports.append(path.joined(separator: "."))
        }
        return .skipChildren
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        if let base = node.inheritanceClause?.inheritedTypes.first?.type {
            let name = base.tokens(viewMode: .sourceAccurate).map(\.text).joined().replacingOccurrences(of: "`", with: "")
            if name == "XCTestCase" || name == "XCTest.XCTestCase" {
                xctest = true
            }
        }
        return .visitChildren
    }
}

// Look only at simple, explicitly typed parameters. Inferred types need the compiler.
struct Consumer: Encodable {
    let type: String
    let function: String
    let cases: Set<String>
}

final class EnumUses: SyntaxVisitor {
    var declarations: [String: Set<String>] = [:]
    var consumers: [Consumer] = []

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        guard node.parent?.is(CodeBlockItemSyntax.self) == true else { return .visitChildren }
        let cases = node.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
        declarations[node.name.text] = Set(cases.flatMap { $0.elements.map { $0.name.text } })
        return .visitChildren
    }

    override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind {
        guard let subject = node.subject.as(DeclReferenceExprSyntax.self) else { return .visitChildren }
        var parent = node.parent
        while let scope = parent, !scope.is(FunctionDeclSyntax.self) {
            if scope.is(ClosureExprSyntax.self) { return .visitChildren }
            parent = scope.parent
        }
        guard let function = parent?.as(FunctionDeclSyntax.self),
              let parameter = function.signature.parameterClause.parameters.first(where: {
                  ($0.secondName ?? $0.firstName).text == subject.baseName.text
              }), let type = parameter.type.as(IdentifierTypeSyntax.self) else { return .visitChildren }

        // Stores narrow a generic action before dispatch. Only trust an adjacent guard in the same block.
        var typeName = type.name.text
        if let statement = node.parent?.as(ExpressionStmtSyntax.self),
           let block = statement.parent?.parent?.as(CodeBlockItemListSyntax.self),
           let previous = block.prefix(while: { $0.position < node.position }).last?.item.as(GuardStmtSyntax.self) {
            let tokens = previous.conditions.tokens(viewMode: .sourceAccurate).map(\.text)
            let name = subject.baseName.text
            if tokens.count == 7, tokens.dropLast().elementsEqual(["let", name, "=", name, "as", "?"]) {
                typeName = tokens[6]
            }
        }

        var cases = Set<String>()
        for item in node.cases {
            // Skip defaults, conditional compilation and patterns we cannot resolve.
            guard let label = item.as(SwitchCaseSyntax.self)?.label.as(SwitchCaseLabelSyntax.self) else { return .visitChildren }
            for pattern in label.caseItems {
                var tokens = pattern.pattern.tokens(viewMode: .sourceAccurate).makeIterator()
                var first = tokens.next()?.text
                if first == "let" || first == "var" { first = tokens.next()?.text }
                guard first == ".", let name = tokens.next()?.text else { return .visitChildren }
                cases.insert(name)
            }
        }
        consumers.append(Consumer(type: typeName, function: function.name.text, cases: cases))
        return .visitChildren
    }
}

struct Facts: Encodable {
    let declarations: [String: Set<String>]
    let consumers: [Consumer]
}

let sources = try JSONDecoder().decode([String].self, from: FileHandle.standardInput.readDataToEndOfFile())
if CommandLine.arguments.contains("--cases") {
    let results = sources.map { source in
        let visitor = EnumUses(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        return Facts(declarations: visitor.declarations, consumers: visitor.consumers)
    }
    FileHandle.standardOutput.write(try JSONEncoder().encode(results))
} else {
    let results = sources.map { source in
        let visitor = Boundaries(viewMode: .sourceAccurate)
        visitor.walk(Parser.parse(source: source))
        return visitor.imports + (visitor.xctest ? ["XCTestCase"] : [])
    }
    FileHandle.standardOutput.write(try JSONEncoder().encode(results))
}
