//
//  ChatModel.swift
//  AgentEval
//

/// Why the model stopped generating a turn.
public enum StopReason: String, Sendable {
    case endTurn
    case toolUse
    case maxTokens
    case refusal
}

/// Token accounting for a turn (best-effort; providers that don't report it use zeros).
public struct Usage: Sendable, Equatable {
    public var inputTokens: Int
    public var outputTokens: Int

    public init(inputTokens: Int = 0, outputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }

    public static func + (lhs: Usage, rhs: Usage) -> Usage {
        Usage(inputTokens: lhs.inputTokens + rhs.inputTokens,
              outputTokens: lhs.outputTokens + rhs.outputTokens)
    }
}

/// One model turn: the assistant content plus why it stopped.
public struct ModelResponse: Sendable {
    public var content: [ContentBlock]
    public var stopReason: StopReason
    public var usage: Usage

    public init(content: [ContentBlock], stopReason: StopReason, usage: Usage = Usage()) {
        self.content = content
        self.stopReason = stopReason
        self.usage = usage
    }

    public var toolCalls: [ToolCall] {
        content.compactMap { if case let .toolUse(c) = $0 { return c } else { return nil } }
    }
}

/// A chat model that can request tools. The one seam the whole framework is
/// built around: swap a `ScriptedModel` for `AnthropicModel` and everything
/// else — the agent loop, the evals — is unchanged.
public protocol ChatModel: Sendable {
    var name: String { get }
    func respond(system: String?, messages: [Message], tools: [ToolSpec]) async throws -> ModelResponse
}
