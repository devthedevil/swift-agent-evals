//
//  main.swift
//  agenteval — run agentic-workflow evals from the command line.
//
//  Usage:
//    agenteval run [--dataset <path>] [--model good|buggy|claude]
//                  [--threshold <0..1>] [--json <out.json>]
//
//  Exits non-zero when the pass rate is below --threshold, so it works as a CI
//  gate: evals become a build check, not an afterthought.
//

import Foundation
import AgentEval

// MARK: - Options

struct Options {
    var datasetPath: String?
    var modelChoice = "good"
    var threshold = 1.0
    var jsonOut: String?
}

func parse() -> Options {
    var o = Options()
    var it = CommandLine.arguments.dropFirst().makeIterator()
    // First bare token may be the subcommand ("run"); accept and ignore it.
    var pending: [String] = []
    while let a = it.next() { pending.append(a) }
    var i = 0
    while i < pending.count {
        let a = pending[i]
        switch a {
        case "run":
            break
        case "--dataset": i += 1; o.datasetPath = pending[safe: i]
        case "--model":   i += 1; o.modelChoice = pending[safe: i] ?? o.modelChoice
        case "--threshold": i += 1; o.threshold = Double(pending[safe: i] ?? "") ?? o.threshold
        case "--json":    i += 1; o.jsonOut = pending[safe: i]
        case "-h", "--help":
            print(helpText); exit(0)
        default:
            FileHandle.standardError.write(Data("Unknown argument: \(a)\n".utf8))
        }
        i += 1
    }
    return o
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

let helpText = """
agenteval — evaluation harness for tool-using agents

USAGE:
  agenteval run [options]

OPTIONS:
  --dataset <path>     JSON dataset (defaults to the bundled math_agent.json)
  --model <name>       good | buggy | claude       (default good)
                         good   deterministic agent that uses the calculator
                         buggy  deterministic agent with a precedence bug
                         claude live Claude via ANTHROPIC_API_KEY
  --threshold <0..1>   fail (exit 1) if pass rate is below this  (default 1.0)
  --json <path>        also write a machine-readable JSON report
  -h, --help           show this help

EXAMPLES:
  agenteval run                              # bundled dataset, good model
  agenteval run --model buggy                # watch the eval catch a regression
  agenteval run --threshold 0.9 --json out.json
"""

// MARK: - Load dataset

func loadCases(_ opts: Options) -> [EvalCase] {
    do {
        if let path = opts.datasetPath {
            return try Dataset.load(contentsOf: URL(fileURLWithPath: path))
        }
        if let url = Bundle.module.url(forResource: "math_agent",
                                       withExtension: "json",
                                       subdirectory: "Datasets") {
            return try Dataset.load(contentsOf: url)
        }
        FileHandle.standardError.write(Data("error: could not locate bundled dataset\n".utf8))
        exit(2)
    } catch {
        FileHandle.standardError.write(Data("error loading dataset: \(error)\n".utf8))
        exit(2)
    }
}

// MARK: - Build the agent

func makeModel(_ choice: String) -> any ChatModel {
    switch choice {
    case "buggy": return DemoModels.buggyMathModel()
    case "claude":
        do {
            return try AnthropicModel()
        } catch {
            FileHandle.standardError.write(Data("error: \(error)\n".utf8))
            exit(2)
        }
    default: return DemoModels.goodMathModel()
    }
}

// MARK: - Run

let opts = parse()
let cases = loadCases(opts)
let model = makeModel(opts.modelChoice)

let systemPrompt = """
You are a precise math assistant. Use the calculator tool for every arithmetic \
question and report the numeric result.
"""
let agent = Agent(model: model,
                  tools: [CalculatorTool()],
                  systemPrompt: systemPrompt,
                  maxSteps: 6)
let runner = EvalRunner(agent: agent)

let suite = await runner.run(cases)
print(EvalReport.console(suite, modelName: model.name))

if let out = opts.jsonOut {
    do {
        let data = try EvalReport.json(suite, modelName: model.name)
        try data.write(to: URL(fileURLWithPath: out))
        print("\nWrote JSON report: \(out)")
    } catch {
        FileHandle.standardError.write(Data("error writing JSON: \(error)\n".utf8))
    }
}

if suite.passRate < opts.threshold {
    print(String(format: "\nFAILED: pass rate %.0f%% is below threshold %.0f%%",
                 suite.passRate * 100, opts.threshold * 100))
    exit(1)
}
