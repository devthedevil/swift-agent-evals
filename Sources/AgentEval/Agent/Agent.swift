//
//  Agent.swift
//  AgentEval
//

import Foundation

public enum AgentError: Error, CustomStringConvertible {
    case maxStepsExceeded(Int)
    case unknownTool(String)

    public var description: String {
        switch self {
        case .maxStepsExceeded(let n): return "Agent exceeded max steps (\(n)) without finishing."
        case .unknownTool(let n): return "Model requested unknown tool '\(n)'."
        }
    }
}

/// A tool-using agent: it drives the model → tool → model loop until the model
/// stops calling tools, capping the number of steps.
///
/// This is deliberately a small, explicit loop rather than a framework. The
/// value the role cares about — evaluation — lives downstream in `EvalRunner`,
/// which grades the `AgentRun` this produces.
public struct Agent: Sendable {
    public let model: any ChatModel
    public let systemPrompt: String?
    public let maxSteps: Int
    private let tools: [String: any Tool]

    public init(model: any ChatModel,
                tools: [any Tool] = [],
                systemPrompt: String? = nil,
                maxSteps: Int = 8) {
        self.model = model
        self.systemPrompt = systemPrompt
        self.maxSteps = maxSteps
        self.tools = Dictionary(uniqueKeysWithValues: tools.map { ($0.spec.name, $0) })
    }

    private var toolSpecs: [ToolSpec] { tools.values.map { $0.spec } }

    /// Runs the agent to completion on `task`, returning a full trace.
    public func run(_ task: String) async throws -> AgentRun {
        let clock = ContinuousClock()
        let start = clock.now

        var messages: [Message] = [.user(task)]
        var steps: [AgentStep] = []
        var totalUsage = Usage()

        for _ in 0..<maxSteps {
            let response = try await model.respond(
                system: systemPrompt, messages: messages, tools: toolSpecs)
            totalUsage = totalUsage + response.usage

            // Record the assistant turn.
            messages.append(Message(role: .assistant, content: response.content))

            let calls = response.toolCalls
            if calls.isEmpty || response.stopReason != .toolUse {
                // Terminal turn.
                steps.append(AgentStep(assistant: response.content,
                                       invocations: [],
                                       stopReason: response.stopReason))
                let elapsed = elapsedMilliseconds(from: start, clock: clock)
                return AgentRun(task: task,
                                steps: steps,
                                finalText: joinedText(response.content),
                                usage: totalUsage,
                                latencyMilliseconds: elapsed,
                                stopReason: response.stopReason)
            }

            // Execute every requested tool and feed results back in one user turn.
            var invocations: [ToolInvocation] = []
            var resultBlocks: [ContentBlock] = []
            for call in calls {
                let result = await execute(call)
                invocations.append(ToolInvocation(call: call, result: result))
                resultBlocks.append(.toolResult(result))
            }
            steps.append(AgentStep(assistant: response.content,
                                   invocations: invocations,
                                   stopReason: .toolUse))
            messages.append(Message(role: .tool, content: resultBlocks))
        }

        throw AgentError.maxStepsExceeded(maxSteps)
    }

    private func execute(_ call: ToolCall) async -> ToolResult {
        guard let tool = tools[call.name] else {
            return ToolResult(toolCallID: call.id,
                              content: "No such tool: \(call.name)",
                              isError: true)
        }
        do {
            let output = try await tool.invoke(call.input)
            return ToolResult(toolCallID: call.id, content: output)
        } catch {
            return ToolResult(toolCallID: call.id,
                              content: "Tool error: \(error)",
                              isError: true)
        }
    }

    private func joinedText(_ content: [ContentBlock]) -> String {
        content.compactMap { if case let .text(t) = $0 { return t } else { return nil } }
            .joined(separator: "\n")
    }

    private func elapsedMilliseconds(from start: ContinuousClock.Instant,
                                     clock: ContinuousClock) -> Double {
        let d = clock.now - start
        return Double(d.components.seconds) * 1000
            + Double(d.components.attoseconds) / 1_000_000_000_000_000
    }
}
