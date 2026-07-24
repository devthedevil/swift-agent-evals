//
//  Message.swift
//  AgentEval
//

/// A single tool invocation requested by the model.
public struct ToolCall: Sendable, Equatable {
    public let id: String
    public let name: String
    public let input: JSONValue

    public init(id: String, name: String, input: JSONValue) {
        self.id = id
        self.name = name
        self.input = input
    }
}

/// The result of executing a `ToolCall`, fed back to the model.
public struct ToolResult: Sendable, Equatable {
    public let toolCallID: String
    public let content: String
    public let isError: Bool

    public init(toolCallID: String, content: String, isError: Bool = false) {
        self.toolCallID = toolCallID
        self.content = content
        self.isError = isError
    }
}

/// A content block within a message. Mirrors the provider-agnostic subset of
/// the Anthropic content-block model (text + tool_use + tool_result).
public enum ContentBlock: Sendable, Equatable {
    case text(String)
    case toolUse(ToolCall)
    case toolResult(ToolResult)
}

/// A conversation message.
public struct Message: Sendable, Equatable {
    public enum Role: String, Sendable {
        case system, user, assistant, tool
    }

    public var role: Role
    public var content: [ContentBlock]

    public init(role: Role, content: [ContentBlock]) {
        self.role = role
        self.content = content
    }

    public static func system(_ text: String) -> Message {
        Message(role: .system, content: [.text(text)])
    }

    public static func user(_ text: String) -> Message {
        Message(role: .user, content: [.text(text)])
    }

    /// Concatenated text of all text blocks in this message.
    public var text: String {
        content.compactMap { if case let .text(t) = $0 { return t } else { return nil } }
            .joined(separator: "\n")
    }

    /// Tool calls requested in this message, in order.
    public var toolCalls: [ToolCall] {
        content.compactMap { if case let .toolUse(c) = $0 { return c } else { return nil } }
    }
}
