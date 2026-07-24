//
//  Grader.swift
//  AgentEval
//

import Foundation

/// The outcome of one grader against one agent run.
public struct GradeResult: Sendable, Equatable {
    public let grader: String
    /// Continuous score in [0, 1].
    public let score: Double
    public let passed: Bool
    public let detail: String

    public init(grader: String, score: Double, passed: Bool, detail: String) {
        self.grader = grader
        self.score = max(0, min(1, score))
        self.passed = passed
        self.detail = detail
    }
}

/// A grader scores an `AgentRun` against a case's expectations. Graders are the
/// unit of measurement — the thing that turns "the agent ran" into "the agent
/// was right", which is what makes shipping decisions data-driven.
public protocol Grader: Sendable {
    var name: String { get }
    func grade(run: AgentRun, case evalCase: EvalCase) -> GradeResult
}

// MARK: - Text graders

/// Exact match after normalization (trim + case-fold + collapse whitespace).
public struct ExactMatchGrader: Grader, Sendable {
    public let name = "exact_match"
    public let expected: String
    public init(expected: String) { self.expected = expected }

    public func grade(run: AgentRun, case evalCase: EvalCase) -> GradeResult {
        let a = Self.normalize(run.finalText)
        let b = Self.normalize(expected)
        let ok = a == b
        return GradeResult(grader: name, score: ok ? 1 : 0, passed: ok,
                           detail: ok ? "matched" : "expected \"\(expected)\", got \"\(run.finalText)\"")
    }

    static func normalize(_ s: String) -> String {
        s.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// Passes when the final answer contains the expected substring (case-insensitive).
public struct ContainsGrader: Grader, Sendable {
    public let name = "contains"
    public let needle: String
    public init(_ needle: String) { self.needle = needle }

    public func grade(run: AgentRun, case evalCase: EvalCase) -> GradeResult {
        let ok = run.finalText.range(of: needle, options: .caseInsensitive) != nil
        return GradeResult(grader: name, score: ok ? 1 : 0, passed: ok,
                           detail: ok ? "found \"\(needle)\"" : "missing \"\(needle)\"")
    }
}

/// Passes when the final answer matches the regular expression.
public struct RegexGrader: Grader, Sendable {
    public let name = "regex"
    public let pattern: String
    public init(_ pattern: String) { self.pattern = pattern }

    public func grade(run: AgentRun, case evalCase: EvalCase) -> GradeResult {
        guard let re = try? NSRegularExpression(pattern: pattern) else {
            return GradeResult(grader: name, score: 0, passed: false,
                               detail: "invalid pattern /\(pattern)/")
        }
        let range = NSRange(run.finalText.startIndex..., in: run.finalText)
        let ok = re.firstMatch(in: run.finalText, range: range) != nil
        return GradeResult(grader: name, score: ok ? 1 : 0, passed: ok,
                           detail: ok ? "matched /\(pattern)/" : "no match for /\(pattern)/")
    }
}

/// Extracts the first number from the answer and compares to `expected` within
/// an absolute tolerance. The score degrades smoothly with distance, so a near
/// miss reads differently from a wild one.
public struct NumericGrader: Grader, Sendable {
    public let name = "numeric"
    public let expected: Double
    public let tolerance: Double
    public init(expected: Double, tolerance: Double = 1e-6) {
        self.expected = expected
        self.tolerance = tolerance
    }

    public func grade(run: AgentRun, case evalCase: EvalCase) -> GradeResult {
        guard let got = Self.firstNumber(in: run.finalText) else {
            return GradeResult(grader: name, score: 0, passed: false,
                               detail: "no number found in \"\(run.finalText)\"")
        }
        let diff = abs(got - expected)
        let ok = diff <= tolerance
        // Graceful score: 1 within tolerance, decaying to 0 by 10x the magnitude.
        let scale = max(abs(expected), 1)
        let score = ok ? 1 : max(0, 1 - diff / (10 * scale))
        return GradeResult(grader: name, score: score, passed: ok,
                           detail: ok ? "\(got) ≈ \(expected)"
                                      : "expected \(expected), got \(got) (Δ\(diff))")
    }

    static func firstNumber(in s: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: #"-?\d+(?:\.\d+)?"#) else { return nil }
        let range = NSRange(s.startIndex..., in: s)
        guard let m = re.firstMatch(in: s, range: range),
              let r = Range(m.range, in: s) else { return nil }
        return Double(s[r])
    }
}

// MARK: - Trajectory grader

/// Grades the *tool trajectory* — the sequence of tools the agent actually
/// called — against an expected set/sequence. Behavioral correctness, not just
/// the final string, is often what separates a good agent from a lucky one.
public struct ToolTrajectoryGrader: Grader, Sendable {
    public let name = "tool_trajectory"
    public let expected: [String]
    /// When true, require the exact ordered sequence; otherwise require the same set.
    public let ordered: Bool

    public init(expected: [String], ordered: Bool = false) {
        self.expected = expected
        self.ordered = ordered
    }

    public func grade(run: AgentRun, case evalCase: EvalCase) -> GradeResult {
        let actual = run.toolTrajectory
        if ordered {
            let ok = actual == expected
            return GradeResult(grader: name, score: ok ? 1 : 0, passed: ok,
                               detail: ok ? "trajectory \(actual)"
                                          : "expected \(expected), got \(actual)")
        } else {
            let want = Set(expected), got = Set(actual)
            let ok = want == got
            // Partial credit: Jaccard overlap.
            let inter = want.intersection(got).count
            let union = want.union(got).count
            let score = union == 0 ? 1 : Double(inter) / Double(union)
            return GradeResult(grader: name, score: ok ? 1 : score, passed: ok,
                               detail: ok ? "used \(got.sorted())"
                                          : "expected \(want.sorted()), used \(got.sorted())")
        }
    }
}
