# AgentEval

A small **agentic-workflow framework and evaluation harness, in Swift.** You
build tool-using agents against one `ChatModel` seam, and you *measure* them with
a grader-based eval suite that runs as a CI gate — so "does the agent actually
work?" is answered with numbers, not vibes.

The whole thing runs **offline and deterministically** (a scripted model stands
in for the LLM), so the tests and evals need no API key. A real **Claude adapter**
(`claude-opus-4-8`, Messages API, tool-use protocol) implements the same protocol
and drops straight in.

```
$ agenteval run --model good
Eval report — model: math-agent-good
────────────────────────────────────────────────────────────────
CASE                  SCORE   TOOLS     RESULT
add-simple            1.00    calculato PASS
precedence            1.00    calculato PASS
parentheses           1.00    calculato PASS
division              1.00    calculato PASS
mixed                 1.00    calculato PASS
nested                1.00    calculato PASS
contains-answer       1.00    calculato PASS
────────────────────────────────────────────────────────────────
pass rate:  100%  (7/7)
mean score: 1.000
latency:    p50 0.02 ms   p95 0.15 ms
tool calls: 7 total
```

Point it at a regressed model and the suite catches it — and the process exits
non-zero, so a bad model fails the build:

```
$ agenteval run --model buggy --threshold 0.9
...
precedence            0.47    -         FAIL
    ↳ numeric: expected 23.0, got 35.0 (Δ12.0)
    ↳ tool_trajectory: expected ["calculator"], used []
...
pass rate:  0%  (0/7)
FAILED: pass rate 0% is below threshold 90%
$ echo $?
1
```

---

## Why this project

The evaluation half is the point. Anything can call an LLM in a loop; the hard,
valuable part is knowing whether what you shipped is better or worse than what
you had. This maps directly to the pieces of the work:

| From the role | Where it lives |
|---|---|
| **Agent design** (tool loop, trajectory, trace) | [`Agent.swift`](Sources/AgentEval/Agent/Agent.swift), [`AgentRun.swift`](Sources/AgentEval/Agent/AgentRun.swift) |
| **Evaluation infrastructure** (graders, metrics, reports) | [`Eval/`](Sources/AgentEval/Eval) |
| **Measurement as a first-class, data-driven gate** | pass rate / mean score / p50·p95 latency + CI threshold |
| **Developer tooling** | the `agenteval` CLI + JSON reports + data-driven datasets |
| **Generative-AI integration** | [`AnthropicModel.swift`](Sources/AgentEval/Providers/AnthropicModel.swift) (Claude, tool use) |
| **Swift, end-to-end** | Swift 6, `async/await`, `Sendable`, SwiftPM, XCTest |

### The one seam everything hangs off

```swift
public protocol ChatModel: Sendable {
    var name: String { get }
    func respond(system: String?, messages: [Message], tools: [ToolSpec]) async throws -> ModelResponse
}
```

`ScriptedModel` (deterministic, for tests/evals) and `AnthropicModel` (real Claude)
both conform. The agent loop and the eval harness never know which one they're
driving — which is exactly what makes the evals reproducible in CI and the same
code path exercise a live model in production.

## How evaluation works

```
 dataset (JSON)                    Agent = ChatModel + tools
      │                                    │
      ▼                                    ▼
  [EvalCase] ──▶ EvalRunner ──▶ agent.run(input) ──▶ AgentRun ──┐
                    │                                            │
                    │           graders score the run ◀─────────┘
                    ▼           (final text, numeric answer,
              CaseResult          tool trajectory, regex, …)
                    │
                    ▼
              SuiteResult ──▶ pass rate · mean score · p50/p95 latency · tool calls
                    │
                    ├──▶ console table  (EvalReport.console)
                    └──▶ JSON artifact  (EvalReport.json)   ──▶ CI gate on --threshold
```

**Graders** are the unit of measurement. Each returns a continuous score in
`[0,1]` plus pass/fail, so near-misses read differently from wild ones:

| Grader | Checks |
|---|---|
| `NumericGrader` | first number in the answer, within tolerance; partial credit by distance |
| `ExactMatchGrader` / `ContainsGrader` / `RegexGrader` | the final text |
| `ToolTrajectoryGrader` | the **sequence of tools** the agent actually called (set or ordered; Jaccard partial credit) |

The trajectory grader is the interesting one: a math agent that guesses `23`
without calling the calculator is *wrong even when it's right*, and grading the
tool trajectory catches that — behavioral correctness, not just output matching.

### Datasets are data

Cases are authored as JSON, so a regression set is something a whole team appends
to without touching Swift ([`math_agent.json`](Sources/CLI/Datasets/math_agent.json)):

```json
{
  "id": "precedence",
  "input": "Compute 3 + 4 * 5.",
  "expect": { "number": 23, "tools": ["calculator"] }
}
```

Each present `expect` field compiles to one grader ([`Dataset.swift`](Sources/AgentEval/Eval/Dataset.swift)).

## Build & run

Requires macOS 13+ and Swift 6 (Xcode toolchain).

```bash
swift build -c release
swift test

# Run the bundled eval suite against the deterministic agent
.build/release/agenteval run --model good

# Watch the suite catch a regressed model, and fail the build
.build/release/agenteval run --model buggy --threshold 0.9

# Emit a machine-readable report for CI / dashboards
.build/release/agenteval run --model good --json report.json

# Run against a live Claude model (needs a key)
export ANTHROPIC_API_KEY=sk-ant-...
.build/release/agenteval run --model claude
```

### CLI options

| Flag | Meaning |
|---|---|
| `--dataset <path>` | JSON dataset (defaults to the bundled `math_agent.json`) |
| `--model good\|buggy\|claude` | which agent to evaluate |
| `--threshold <0..1>` | exit non-zero if pass rate is below this (the CI gate) |
| `--json <path>` | also write a JSON report |

## Using the library

```swift
import AgentEval

// 1. An agent = a model + tools. Swap ScriptedModel for AnthropicModel() to go live.
let agent = Agent(
    model: DemoModels.goodMathModel(),
    tools: [CalculatorTool()],
    systemPrompt: "Use the calculator for every arithmetic question."
)

// 2. Run it — you get a full trace: final text, tool trajectory, usage, latency.
let run = try await agent.run("What is 3 + 4 * 5?")
print(run.finalText)         // "The answer is 23."
print(run.toolTrajectory)    // ["calculator"]

// 3. Evaluate a suite and gate on the metrics.
let suite = await EvalRunner(agent: agent).run([
    EvalCase(id: "precedence", input: "Compute 3 + 4 * 5.",
             graders: [NumericGrader(expected: 23),
                       ToolTrajectoryGrader(expected: ["calculator"])])
])
print(suite.passRate)        // 1.0
print(EvalReport.console(suite, modelName: agent.model.name))
```

## Layout

```
Sources/
  AgentEval/                     the library
    Core/       Message, Tool, ChatModel, JSONValue   — provider-agnostic model
    Agent/      Agent (tool loop), AgentRun (trace)
    Eval/       Grader + graders, EvalCase, EvalRunner, SuiteResult, EvalReport, Dataset
    Tools/      CalculatorTool  (recursive-descent arithmetic — no eval, no ObjC exceptions)
    Providers/  ScriptedModel (deterministic), AnthropicModel (live Claude via URLSession)
  CLI/          agenteval  — the command-line runner + bundled dataset
Tests/          calculator, agent loop, graders, and an end-to-end good-vs-buggy suite
```

## Tests

`swift test` covers the pieces that matter:

- **Calculator** respects operator precedence and rejects non-arithmetic input.
- **Agent loop** — the good agent calls the tool then answers; the buggy agent
  skips it and gets precedence wrong.
- **Graders** — numeric tolerance + partial credit, tool-trajectory set matching.
- **End-to-end** — the same suite scores the good model at 100% and the buggy
  model below 100%, proving the harness catches the regression.

## Notes & scope

- The Claude adapter speaks the Messages API over `URLSession` (Swift has no
  official Anthropic SDK). It's untested by the suite on purpose — the tests use
  the deterministic model so CI is hermetic and key-free.
- The demo domain (a math agent + calculator) is deliberately small so the
  **framework** — the model seam, the tool loop, the graders, the metrics, the CI
  gate — is what's on display, not the toy task.

## License

MIT — see [LICENSE](LICENSE).
