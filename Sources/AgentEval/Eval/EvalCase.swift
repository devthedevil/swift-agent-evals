//
//  EvalCase.swift
//  AgentEval
//

/// A single evaluation case: an input for the agent plus the graders that
/// decide whether the resulting run was correct.
public struct EvalCase: Sendable {
    public let id: String
    public let input: String
    public let graders: [any Grader]
    /// A case passes when its weighted score meets this threshold.
    public let passThreshold: Double

    public init(id: String,
                input: String,
                graders: [any Grader],
                passThreshold: Double = 1.0) {
        self.id = id
        self.input = input
        self.graders = graders
        self.passThreshold = passThreshold
    }
}
