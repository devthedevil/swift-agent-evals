//
//  Dataset.swift
//  AgentEval
//
//  Loads eval suites from JSON so cases are authored as data, not code — the
//  natural home for a growing regression set a whole team contributes to.
//

import Foundation

/// The on-disk shape of one case's expectations. Every field is optional; each
/// present field contributes one grader.
public struct ExpectationSpec: Codable, Sendable {
    public var equals: String?
    public var contains: String?
    public var regex: String?
    public var number: Double?
    public var tolerance: Double?
    public var tools: [String]?
    public var toolsOrdered: Bool?
    public var threshold: Double?
}

/// The on-disk shape of one case.
public struct CaseSpec: Codable, Sendable {
    public var id: String
    public var input: String
    public var expect: ExpectationSpec
}

/// The on-disk shape of a dataset file.
public struct DatasetSpec: Codable, Sendable {
    public var name: String?
    public var cases: [CaseSpec]
}

public enum Dataset {
    /// Loads and compiles a dataset file into runnable `EvalCase`s.
    public static func load(contentsOf url: URL) throws -> [EvalCase] {
        let data = try Data(contentsOf: url)
        let spec = try JSONDecoder().decode(DatasetSpec.self, from: data)
        return spec.cases.map(compile)
    }

    /// Compiles a dataset from raw JSON data.
    public static func load(data: Data) throws -> [EvalCase] {
        let spec = try JSONDecoder().decode(DatasetSpec.self, from: data)
        return spec.cases.map(compile)
    }

    static func compile(_ spec: CaseSpec) -> EvalCase {
        var graders: [any Grader] = []
        let e = spec.expect
        if let v = e.equals { graders.append(ExactMatchGrader(expected: v)) }
        if let v = e.contains { graders.append(ContainsGrader(v)) }
        if let v = e.regex { graders.append(RegexGrader(v)) }
        if let v = e.number {
            graders.append(NumericGrader(expected: v, tolerance: e.tolerance ?? 1e-6))
        }
        if let v = e.tools {
            graders.append(ToolTrajectoryGrader(expected: v, ordered: e.toolsOrdered ?? false))
        }
        return EvalCase(id: spec.id,
                        input: spec.input,
                        graders: graders,
                        passThreshold: e.threshold ?? 1.0)
    }
}
