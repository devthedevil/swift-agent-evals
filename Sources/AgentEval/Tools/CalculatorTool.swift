//
//  CalculatorTool.swift
//  AgentEval
//

import Foundation

/// Evaluates an arithmetic expression. A deliberately small, dependency-free
/// tool used by the demo math agent — enough surface to exercise the full
/// model → tool → model loop and the trajectory grader.
public struct CalculatorTool: Tool, Sendable {
    public init() {}

    public var spec: ToolSpec {
        ToolSpec(
            name: "calculator",
            description: "Evaluate an arithmetic expression such as \"3 * (4 + 5)\". "
                       + "Supports + - * / and parentheses.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "expression": .object([
                        "type": .string("string"),
                        "description": .string("The arithmetic expression to evaluate."),
                    ])
                ]),
                "required": .array([.string("expression")]),
            ])
        )
    }

    public func invoke(_ input: JSONValue) async throws -> String {
        guard let expr = input["expression"]?.stringValue else {
            throw CalculatorError.missingExpression
        }
        return try CalculatorTool.evaluate(expr)
    }

    enum CalculatorError: Error, CustomStringConvertible {
        case missingExpression
        case invalidExpression(String)
        var description: String {
            switch self {
            case .missingExpression: return "missing 'expression'"
            case .invalidExpression(let e): return "could not evaluate: \(e)"
            }
        }
    }

    /// Evaluates `expr` with a hand-written recursive-descent parser over
    /// `+ - * / ( )`. No `eval`, no code execution, and no ObjC exceptions —
    /// malformed input throws a Swift error the caller can handle.
    static func evaluate(_ expr: String) throws -> String {
        // Reject anything that isn't arithmetic (letters, quotes, shell chars).
        let allowed = CharacterSet(charactersIn: "0123456789.+-*/() ")
        guard expr.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw CalculatorError.invalidExpression(expr)
        }
        var parser = Parser(tokens: try tokenize(expr), source: expr)
        let value = try parser.parseExpression()
        try parser.expectEnd()

        if value.rounded() == value && abs(value) < 1e15 {
            return String(Int(value))
        }
        return String(value)
    }

    // MARK: - Tokenizer

    enum Token: Equatable {
        case number(Double)
        case plus, minus, star, slash, lparen, rparen
    }

    static func tokenize(_ expr: String) throws -> [Token] {
        var tokens: [Token] = []
        let chars = Array(expr)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            switch c {
            case " ": i += 1
            case "+": tokens.append(.plus); i += 1
            case "-": tokens.append(.minus); i += 1
            case "*": tokens.append(.star); i += 1
            case "/": tokens.append(.slash); i += 1
            case "(": tokens.append(.lparen); i += 1
            case ")": tokens.append(.rparen); i += 1
            default:
                // Number run of [0-9.]; a lone "." (stray sentence punctuation) is skipped.
                var s = ""
                while i < chars.count, chars[i].isNumber || chars[i] == "." {
                    s.append(chars[i]); i += 1
                }
                if s == "." { continue }
                guard let d = Double(s) else {
                    throw CalculatorError.invalidExpression(expr)
                }
                tokens.append(.number(d))
            }
        }
        return tokens
    }

    // MARK: - Recursive-descent parser
    //   expression := term (('+' | '-') term)*
    //   term       := factor (('*' | '/') factor)*
    //   factor     := number | '(' expression ')' | '-' factor

    struct Parser {
        let tokens: [Token]
        let source: String
        var pos = 0

        init(tokens: [Token], source: String) {
            self.tokens = tokens
            self.source = source
        }

        var current: Token? { pos < tokens.count ? tokens[pos] : nil }

        mutating func parseExpression() throws -> Double {
            var value = try parseTerm()
            while let t = current, t == .plus || t == .minus {
                pos += 1
                let rhs = try parseTerm()
                value = (t == .plus) ? value + rhs : value - rhs
            }
            return value
        }

        mutating func parseTerm() throws -> Double {
            var value = try parseFactor()
            while let t = current, t == .star || t == .slash {
                pos += 1
                let rhs = try parseFactor()
                if t == .slash {
                    guard rhs != 0 else { throw CalculatorError.invalidExpression("division by zero") }
                    value /= rhs
                } else {
                    value *= rhs
                }
            }
            return value
        }

        mutating func parseFactor() throws -> Double {
            switch current {
            case .number(let d):
                pos += 1
                return d
            case .minus:
                pos += 1
                return try -parseFactor()
            case .lparen:
                pos += 1
                let value = try parseExpression()
                guard current == .rparen else { throw CalculatorError.invalidExpression(source) }
                pos += 1
                return value
            default:
                throw CalculatorError.invalidExpression(source)
            }
        }

        func expectEnd() throws {
            if pos != tokens.count { throw CalculatorError.invalidExpression(source) }
        }
    }
}
