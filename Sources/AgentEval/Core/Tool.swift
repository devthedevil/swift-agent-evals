//
//  Tool.swift
//  AgentEval
//

/// A tool the agent can call. `spec` is what the model sees; `invoke` is what
/// the harness runs when the model asks for it.
public protocol Tool: Sendable {
    var spec: ToolSpec { get }
    func invoke(_ input: JSONValue) async throws -> String
}

/// The model-facing declaration of a tool (name, description, JSON-Schema input).
public struct ToolSpec: Sendable, Equatable {
    public let name: String
    public let description: String
    public let inputSchema: JSONValue

    public init(name: String, description: String, inputSchema: JSONValue) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}
