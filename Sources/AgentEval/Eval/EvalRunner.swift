//
//  EvalRunner.swift
//  AgentEval
//

import Foundation

/// Per-case evaluation result.
public struct CaseResult: Sendable {
    public let id: String
    public let input: String
    public let grades: [GradeResult]
    public let score: Double
    public let passed: Bool
    public let finalText: String
    public let toolTrajectory: [String]
    public let latencyMilliseconds: Double
    public let usage: Usage
    /// Populated when the agent errored instead of producing a run.
    public let error: String?
}

/// Aggregate metrics across a suite — the numbers a team would gate a release on.
public struct SuiteResult: Sendable {
    public let cases: [CaseResult]

    public var count: Int { cases.count }
    public var passed: Int { cases.filter { $0.passed }.count }
    public var passRate: Double { count == 0 ? 0 : Double(passed) / Double(count) }
    public var meanScore: Double {
        count == 0 ? 0 : cases.map { $0.score }.reduce(0, +) / Double(count)
    }
    public var totalToolCalls: Int { cases.reduce(0) { $0 + $1.toolTrajectory.count } }

    public var p50LatencyMilliseconds: Double { percentileLatency(0.50) }
    public var p95LatencyMilliseconds: Double { percentileLatency(0.95) }

    public var failures: [CaseResult] { cases.filter { !$0.passed } }

    private func percentileLatency(_ p: Double) -> Double {
        let xs = cases.map { $0.latencyMilliseconds }.sorted()
        guard !xs.isEmpty else { return 0 }
        let idx = Int((Double(xs.count - 1) * p).rounded())
        return xs[idx]
    }
}

/// Runs an agent over a suite of cases and aggregates the results.
///
/// This is the piece the role centers on: measurement infrastructure that turns
/// "we shipped an agent" into "here is whether it works, with numbers."
public struct EvalRunner: Sendable {
    public let agent: Agent
    public init(agent: Agent) { self.agent = agent }

    public func run(_ suite: [EvalCase]) async -> SuiteResult {
        var results: [CaseResult] = []
        for evalCase in suite {
            results.append(await evaluate(evalCase))
        }
        return SuiteResult(cases: results)
    }

    private func evaluate(_ evalCase: EvalCase) async -> CaseResult {
        do {
            let run = try await agent.run(evalCase.input)
            let grades = evalCase.graders.map { $0.grade(run: run, case: evalCase) }
            let score = grades.isEmpty ? 0 : grades.map { $0.score }.reduce(0, +) / Double(grades.count)
            let passed = grades.allSatisfy { $0.passed } && score >= evalCase.passThreshold
            return CaseResult(id: evalCase.id,
                              input: evalCase.input,
                              grades: grades,
                              score: score,
                              passed: passed,
                              finalText: run.finalText,
                              toolTrajectory: run.toolTrajectory,
                              latencyMilliseconds: run.latencyMilliseconds,
                              usage: run.usage,
                              error: nil)
        } catch {
            return CaseResult(id: evalCase.id,
                              input: evalCase.input,
                              grades: [],
                              score: 0,
                              passed: false,
                              finalText: "",
                              toolTrajectory: [],
                              latencyMilliseconds: 0,
                              usage: Usage(),
                              error: "\(error)")
        }
    }
}
