import XCTest
@testable import EmbedLinkCore

final class AgentProgressTests: XCTestCase {
    func testStagesGoUp() {
        let a = AgentProgress.progress(.booting(firstStart: true), secondsInStage: 10).percent
        let b = AgentProgress.progress(.booting(firstStart: true), secondsInStage: 300).percent
        let c = AgentProgress.progress(.startingClaude, secondsInStage: 0).percent
        XCTAssertLessThan(a, b)
        XCTAssertLessThanOrEqual(b, c)
        XCTAssertEqual(AgentProgress.progress(.running, secondsInStage: 0).percent, 100)
    }

    func testNeverPassesTheStage() {
        let p = AgentProgress.progress(.startingClaude, secondsInStage: 100_000).percent
        XCTAssertLessThan(p, 75)
        XCTAssertGreaterThan(p, 72)
    }

    func testStepIndexAndMessages() {
        XCTAssertEqual(AgentProgress.progress(.booting(firstStart: true), secondsInStage: 400).step, 1)
        XCTAssertEqual(AgentProgress.progress(.booting(firstStart: false), secondsInStage: 1).step, 1)
        XCTAssertEqual(AgentProgress.startingStage(message: "Getting the sign-in link…"), .signInLink)
        XCTAssertEqual(AgentProgress.startingStage(message: "Starting Claude…"), .startingClaude)
        XCTAssertEqual(AgentProgress.eta(.waitingForSignIn, secondsInStage: 3), "waiting for you")
    }
}
