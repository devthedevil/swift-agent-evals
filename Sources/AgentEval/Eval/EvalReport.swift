//
//  EvalReport.swift
//  AgentEval
//

import Foundation

/// Renders a `SuiteResult` for humans (console) and machines (JSON).
public enum EvalReport {

    /// A compact, aligned console table plus a summary line.
    public static func console(_ suite: SuiteResult, modelName: String) -> String {
        var lines: [String] = []
        lines.append("Eval report — model: \(modelName)")
        lines.append(String(repeating: "─", count: 64))
        lines.append(pad("CASE", 22) + pad("SCORE", 8) + pad("TOOLS", 10) + "RESULT")

        for c in suite.cases {
            let status = c.passed ? "PASS" : "FAIL"
            let tools = c.toolTrajectory.isEmpty ? "-" : c.toolTrajectory.joined(separator: ",")
            lines.append(pad(c.id, 22)
                         + pad(String(format: "%.2f", c.score), 8)
                         + pad(String(tools.prefix(9)), 10)
                         + status)
            if !c.passed {
                if let e = c.error {
                    lines.append("    ↳ error: \(e)")
                } else {
                    for g in c.grades where !g.passed {
                        lines.append("    ↳ \(g.grader): \(g.detail)")
                    }
                }
            }
        }

        lines.append(String(repeating: "─", count: 64))
        lines.append(String(format: "pass rate:  %.0f%%  (%d/%d)",
                            suite.passRate * 100, suite.passed, suite.count))
        lines.append(String(format: "mean score: %.3f", suite.meanScore))
        lines.append(String(format: "latency:    p50 %.2f ms   p95 %.2f ms",
                            suite.p50LatencyMilliseconds, suite.p95LatencyMilliseconds))
        lines.append("tool calls: \(suite.totalToolCalls) total")
        return lines.joined(separator: "\n")
    }

    /// Machine-readable JSON, suitable for CI artifacts or dashboards.
    public static func json(_ suite: SuiteResult, modelName: String) throws -> Data {
        let payload = ReportPayload(
            model: modelName,
            passRate: suite.passRate,
            meanScore: suite.meanScore,
            passed: suite.passed,
            total: suite.count,
            p50LatencyMs: suite.p50LatencyMilliseconds,
            p95LatencyMs: suite.p95LatencyMilliseconds,
            totalToolCalls: suite.totalToolCalls,
            cases: suite.cases.map {
                CasePayload(id: $0.id,
                            passed: $0.passed,
                            score: $0.score,
                            finalText: $0.finalText,
                            toolTrajectory: $0.toolTrajectory,
                            latencyMs: $0.latencyMilliseconds,
                            grades: $0.grades.map {
                                GradePayload(grader: $0.grader, score: $0.score,
                                             passed: $0.passed, detail: $0.detail)
                            },
                            error: $0.error)
            })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    private static func pad(_ s: String, _ width: Int) -> String {
        s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
    }
}

// MARK: - JSON payload types

private struct ReportPayload: Encodable {
    let model: String
    let passRate: Double
    let meanScore: Double
    let passed: Int
    let total: Int
    let p50LatencyMs: Double
    let p95LatencyMs: Double
    let totalToolCalls: Int
    let cases: [CasePayload]
}

private struct CasePayload: Encodable {
    let id: String
    let passed: Bool
    let score: Double
    let finalText: String
    let toolTrajectory: [String]
    let latencyMs: Double
    let grades: [GradePayload]
    let error: String?
}

private struct GradePayload: Encodable {
    let grader: String
    let score: Double
    let passed: Bool
    let detail: String
}
