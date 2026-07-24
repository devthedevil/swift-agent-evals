//
//  AgentRun.swift
//  AgentEval
//

import Foundation

/// One executed tool call and its result within a step.
public struct ToolInvocation: Sendable, Equatable {
    public let call: ToolCall
    public let result: ToolResult
}

/// A single turn of the agent loop: the model's output plus any tools run.
public struct AgentStep: Sendable {
    public let assistant: [ContentBlock]
    public let invocations: [ToolInvocation]
    public let stopReason: StopReason
}

/// The full record of an agent run — the object evals grade against.
///
/// Everything a grader could want is captured here: the final answer, the
/// ordered tool trajectory, per-step detail, token usage, and wall-clock latency.
public struct AgentRun: Sendable {
    public let task: String
    public let steps: [AgentStep]
    public let finalText: String
    public let usage: Usage
    public let latencyMilliseconds: Double
    /// The model's stop reason on its final turn.
    public let stopReason: StopReason

    /// Names of the tools called, in the order they were called.
    public var toolTrajectory: [String] {
        steps.flatMap { $0.invocations.map { $0.call.name } }
    }

    public var toolCallCount: Int {
        steps.reduce(0) { $0 + $1.invocations.count }
    }
}
