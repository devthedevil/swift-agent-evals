//
//  AnthropicModel.swift
//  AgentEval
//
//  A real ChatModel backed by the Anthropic Messages API (Claude). Swift has no
//  official Anthropic SDK, so this speaks the HTTP wire format directly via
//  URLSession — POST /v1/messages with the tool-use content-block protocol.
//
//  It conforms to the same `ChatModel` protocol as `ScriptedModel`, so the agent
//  loop and the eval harness drive it unchanged. Tests never touch it (they use
//  the deterministic scripted models), so the suite runs offline with no key.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct AnthropicModel: ChatModel, Sendable {
    public let name: String
    public let model: String
    public let maxTokens: Int
    private let apiKey: String
    private let apiVersion = "2023-06-01"
    private let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private let session: URLSession

    public enum ModelError: Error, CustomStringConvertible {
        case missingAPIKey
        case httpError(status: Int, body: String)
        case decodeFailed(String)

        public var description: String {
            switch self {
            case .missingAPIKey:
                return "ANTHROPIC_API_KEY is not set."
            case .httpError(let status, let body):
                return "Anthropic API error (HTTP \(status)): \(body)"
            case .decodeFailed(let m):
                return "Failed to decode Anthropic response: \(m)"
            }
        }
    }

    /// - Parameter apiKey: defaults to the `ANTHROPIC_API_KEY` environment variable.
    public init(model: String = "claude-opus-4-8",
                maxTokens: Int = 4096,
                apiKey: String? = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"],
                session: URLSession = .shared) throws {
        guard let key = apiKey, !key.isEmpty else { throw ModelError.missingAPIKey }
        self.name = model
        self.model = model
        self.maxTokens = maxTokens
        self.apiKey = key
        self.session = session
    }

    public func respond(system: String?, messages: [Message], tools: [ToolSpec]) async throws -> ModelResponse {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try encodeRequestBody(system: system, messages: messages, tools: tools)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ModelError.httpError(status: -1, body: "no HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ModelError.httpError(status: http.statusCode,
                                       body: String(data: data, encoding: .utf8) ?? "")
        }
        return try decodeResponse(data)
    }

    // MARK: - Wire encoding (request)

    private func encodeRequestBody(system: String?, messages: [Message], tools: [ToolSpec]) throws -> Data {
        var body: [String: JSONValue] = [
            "model": .string(model),
            "max_tokens": .number(Double(maxTokens)),
            "messages": .array(messages.compactMap(wireMessage)),
        ]
        if let system, !system.isEmpty {
            body["system"] = .string(system)
        }
        if !tools.isEmpty {
            body["tools"] = .array(tools.map(wireTool))
        }
        return try JSONEncoder().encode(JSONValue.object(body))
    }

    /// Maps our role/content model to the Anthropic message shape. The `system`
    /// role is carried in the top-level `system` field, so it's dropped here.
    private func wireMessage(_ message: Message) -> JSONValue? {
        let role: String
        switch message.role {
        case .system: return nil
        case .user, .tool: role = "user"   // tool_result blocks ride in a user turn
        case .assistant: role = "assistant"
        }
        return .object([
            "role": .string(role),
            "content": .array(message.content.map(wireBlock)),
        ])
    }

    private func wireBlock(_ block: ContentBlock) -> JSONValue {
        switch block {
        case let .text(t):
            return .object(["type": .string("text"), "text": .string(t)])
        case let .toolUse(call):
            return .object([
                "type": .string("tool_use"),
                "id": .string(call.id),
                "name": .string(call.name),
                "input": call.input,
            ])
        case let .toolResult(r):
            return .object([
                "type": .string("tool_result"),
                "tool_use_id": .string(r.toolCallID),
                "content": .string(r.content),
                "is_error": .bool(r.isError),
            ])
        }
    }

    private func wireTool(_ spec: ToolSpec) -> JSONValue {
        .object([
            "name": .string(spec.name),
            "description": .string(spec.description),
            "input_schema": spec.inputSchema,
        ])
    }

    // MARK: - Wire decoding (response)

    private func decodeResponse(_ data: Data) throws -> ModelResponse {
        let wire: WireResponse
        do {
            wire = try JSONDecoder().decode(WireResponse.self, from: data)
        } catch {
            throw ModelError.decodeFailed("\(error)")
        }
        let blocks: [ContentBlock] = wire.content.compactMap { b in
            switch b.type {
            case "text":
                return b.text.map { .text($0) }
            case "tool_use":
                guard let id = b.id, let name = b.name else { return nil }
                return .toolUse(ToolCall(id: id, name: name, input: b.input ?? .object([:])))
            default:
                return nil
            }
        }
        let stop: StopReason
        switch wire.stop_reason {
        case "tool_use": stop = .toolUse
        case "max_tokens": stop = .maxTokens
        case "refusal": stop = .refusal
        default: stop = .endTurn
        }
        return ModelResponse(
            content: blocks,
            stopReason: stop,
            usage: Usage(inputTokens: wire.usage?.input_tokens ?? 0,
                         outputTokens: wire.usage?.output_tokens ?? 0))
    }

    private struct WireResponse: Decodable {
        let content: [WireBlock]
        let stop_reason: String?
        let usage: WireUsage?
    }
    private struct WireBlock: Decodable {
        let type: String
        let text: String?
        let id: String?
        let name: String?
        let input: JSONValue?
    }
    private struct WireUsage: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
    }
}
