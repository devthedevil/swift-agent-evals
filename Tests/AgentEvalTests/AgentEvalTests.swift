import XCTest
@testable import AgentEval

final class AgentEvalTests: XCTestCase {

    // MARK: Calculator tool

    func testCalculatorRespectsPrecedence() throws {
        XCTAssertEqual(try CalculatorTool.evaluate("3 + 4 * 5"), "23")
        XCTAssertEqual(try CalculatorTool.evaluate("(12 + 8) * 3"), "60")
        XCTAssertEqual(try CalculatorTool.evaluate("144 / 12"), "12")
    }

    func testCalculatorRejectsNonArithmetic() {
        XCTAssertThrowsError(try CalculatorTool.evaluate("system('rm -rf /')"))
    }

    // MARK: Agent loop

    func testGoodAgentUsesCalculatorAndAnswers() async throws {
        let agent = Agent(model: DemoModels.goodMathModel(), tools: [CalculatorTool()])
        let run = try await agent.run("What is 3 + 4 * 5?")
        XCTAssertEqual(run.toolTrajectory, ["calculator"])
        XCTAssertTrue(run.finalText.contains("23"), run.finalText)
        XCTAssertEqual(run.stopReason, .endTurn)
        // Two model turns: tool request, then final answer.
        XCTAssertEqual(run.steps.count, 2)
    }

    func testBuggyAgentGetsPrecedenceWrong() async throws {
        let agent = Agent(model: DemoModels.buggyMathModel(), tools: [CalculatorTool()])
        let run = try await agent.run("What is 3 + 4 * 5?")
        // Left-to-right: (3+4)*5 = 35, not 23.
        XCTAssertTrue(run.finalText.contains("35"), run.finalText)
        XCTAssertTrue(run.toolTrajectory.isEmpty, "buggy model shouldn't call the tool")
    }

    // MARK: Graders

    func testNumericGraderToleranceAndPartialCredit() async throws {
        let run = try await Agent(model: DemoModels.goodMathModel(),
                                  tools: [CalculatorTool()]).run("What is 100 - 6 * 7?")
        // finalText contains 58.
        let exact = NumericGrader(expected: 58).grade(run: run, case: dummyCase())
        XCTAssertTrue(exact.passed)
        XCTAssertEqual(exact.score, 1.0, accuracy: 1e-9)

        let wrong = NumericGrader(expected: 999).grade(run: run, case: dummyCase())
        XCTAssertFalse(wrong.passed)
        XCTAssertLessThan(wrong.score, 1.0)
    }

    func testToolTrajectoryGrader() async throws {
        let run = try await Agent(model: DemoModels.goodMathModel(),
                                  tools: [CalculatorTool()]).run("What is 9 * 9?")
        let ok = ToolTrajectoryGrader(expected: ["calculator"]).grade(run: run, case: dummyCase())
        XCTAssertTrue(ok.passed)

        let miss = ToolTrajectoryGrader(expected: ["search"]).grade(run: run, case: dummyCase())
        XCTAssertFalse(miss.passed)
        XCTAssertEqual(miss.score, 0.0, accuracy: 1e-9) // no overlap
    }

    // MARK: End-to-end suite — the core value: evals catch the regression

    func testSuiteDistinguishesGoodFromBuggyModel() async throws {
        let cases = try Dataset.load(data: Self.datasetJSON)

        let good = EvalRunner(agent: Agent(model: DemoModels.goodMathModel(),
                                           tools: [CalculatorTool()]))
        let buggy = EvalRunner(agent: Agent(model: DemoModels.buggyMathModel(),
                                            tools: [CalculatorTool()]))

        let goodResult = await good.run(cases)
        let buggyResult = await buggy.run(cases)

        XCTAssertEqual(goodResult.passRate, 1.0, accuracy: 1e-9,
                       "the correct model should pass every case")
        XCTAssertLessThan(buggyResult.passRate, 1.0,
                          "the eval suite must catch the buggy model")
        XCTAssertGreaterThan(goodResult.meanScore, buggyResult.meanScore)
    }

    func testReportJSONIsWellFormed() async throws {
        let cases = try Dataset.load(data: Self.datasetJSON)
        let suite = await EvalRunner(agent: Agent(model: DemoModels.goodMathModel(),
                                                  tools: [CalculatorTool()])).run(cases)
        let data = try EvalReport.json(suite, modelName: "test")
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertNotNil(obj?["passRate"])
        XCTAssertNotNil(obj?["cases"])
    }

    // MARK: helpers

    private func dummyCase() -> EvalCase {
        EvalCase(id: "x", input: "", graders: [])
    }

    static let datasetJSON = Data("""
    {
      "name": "test",
      "cases": [
        { "id": "a", "input": "What is 3 + 4 * 5?", "expect": { "number": 23, "tools": ["calculator"] } },
        { "id": "b", "input": "Compute 100 - 6 * 7.", "expect": { "number": 58, "tools": ["calculator"] } },
        { "id": "c", "input": "Evaluate (12 + 8) * 3.", "expect": { "number": 60, "tools": ["calculator"] } }
      ]
    }
    """.utf8)
}
