//
//  ScriptedModel.swift
//  AgentEval
//
//  A deterministic ChatModel driven by a policy closure. This is what makes the
//  whole framework testable and its evals reproducible without a network or API
//  key: swap ScriptedModel for AnthropicModel and nothing else changes.
//

import Foundation

/// A model whose behavior is a pure function of the conversation so far.
public struct ScriptedModel: ChatModel, Sendable {
    public let name: String
    private let policy: @Sendable (_ system: String?, _ messages: [Message], _ tools: [ToolSpec]) -> ModelResponse

    public init(name: String,
                policy: @escaping @Sendable (_ system: String?, _ messages: [Message], _ tools: [ToolSpec]) -> ModelResponse) {
        self.name = name
        self.policy = policy
    }

    public func respond(system: String?, messages: [Message], tools: [ToolSpec]) async throws -> ModelResponse {
        policy(system, messages, tools)
    }
}

// MARK: - Demo math policies

/// A collection of built-in deterministic agents for the math demo. The "good"
/// model uses the calculator correctly; the "buggy" one answers from a flawed
/// mental estimate — so an eval suite catches the regression the way a real one
/// would flag a bad model version.
public enum DemoModels {

    /// Uses the calculator tool, then reports its result. Correct.
    public static func goodMathModel() -> ScriptedModel {
        ScriptedModel(name: "math-agent-good") { _, messages, _ in
            // If the last message carries a tool result, produce the final answer.
            if let result = latestToolResult(messages) {
                return ModelResponse(
                    content: [.text("The answer is \(result).")],
                    stopReason: .endTurn,
                    usage: Usage(inputTokens: 40, outputTokens: 8))
            }
            // Otherwise, extract the arithmetic and call the calculator.
            let task = firstUserText(messages)
            let expr = extractExpression(from: task)
            return ModelResponse(
                content: [.toolUse(ToolCall(id: "call_1",
                                            name: "calculator",
                                            input: .object(["expression": .string(expr)])))],
                stopReason: .toolUse,
                usage: Usage(inputTokens: 60, outputTokens: 12))
        }
    }

    /// Skips the calculator and answers from a broken heuristic (drops precedence,
    /// evaluates strictly left-to-right). Wrong on anything with `*`/`/` after `+`.
    public static func buggyMathModel() -> ScriptedModel {
        ScriptedModel(name: "math-agent-buggy") { _, messages, _ in
            let task = firstUserText(messages)
            let expr = extractExpression(from: task)
            let guess = leftToRightEval(expr)
            return ModelResponse(
                content: [.text("The answer is \(guess).")],
                stopReason: .endTurn,
                usage: Usage(inputTokens: 55, outputTokens: 7))
        }
    }

    // MARK: helpers

    static func firstUserText(_ messages: [Message]) -> String {
        messages.first(where: { $0.role == .user })?.text ?? ""
    }

    static func latestToolResult(_ messages: [Message]) -> String? {
        for message in messages.reversed() {
            for block in message.content {
                if case let .toolResult(r) = block { return r.content }
            }
        }
        return nil
    }

    /// Pulls the arithmetic expression out of a word problem, keeping only
    /// arithmetic characters.
    static func extractExpression(from task: String) -> String {
        let kept = task.unicodeScalars.filter { s in
            "0123456789.+-*/() ".unicodeScalars.contains(s)
        }
        let expr = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
        return expr.isEmpty ? "0" : expr
    }

    /// Broken evaluator: ignores operator precedence. Used only by the buggy model.
    static func leftToRightEval(_ expr: String) -> String {
        let cleaned = expr.replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
        var acc: Double? = nil
        var op: Character = "+"
        var numberBuffer = ""
        func flush() {
            guard let value = Double(numberBuffer) else { return }
            if acc == nil { acc = value; return }
            switch op {
            case "+": acc! += value
            case "-": acc! -= value
            case "*": acc! *= value
            case "/": acc! = value == 0 ? acc! : acc! / value
            default: break
            }
        }
        for ch in cleaned {
            if ch.isNumber || ch == "." {
                numberBuffer.append(ch)
            } else if "+-*/".contains(ch) {
                flush(); numberBuffer = ""; op = ch
            }
        }
        flush()
        let d = acc ?? 0
        return d.rounded() == d ? String(Int(d)) : String(d)
    }
}
