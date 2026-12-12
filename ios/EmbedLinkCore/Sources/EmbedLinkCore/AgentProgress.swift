import Foundation

/// v0.11: how far the Agent's wake-up is, as steps and a percentage. Only the stage comes from the daemon;
/// inside a stage the percentage follows typical times on a phone and slows down near the end of the stage,
/// so it never reaches the next stage on its own.
public enum AgentProgress {
    public static let steps = ["Unpack Debian", "Boot Debian", "Start Claude Code", "Get the sign-in link", "Connect to the Claude app"]

    public enum Stage: Equatable, Sendable {
        case booting(firstStart: Bool)
        case startingClaude
        case signInLink
        case waitingForSignIn
        case checking
        case running
    }

    /// The daemon's `starting` message tells which part of starting it is in.
    public static func startingStage(message: String) -> Stage {
        message.localizedCaseInsensitiveContains("sign-in link") ? .signInLink : .startingClaude
    }

    struct Span { let from: Double; let to: Double; let seconds: Double; let step: Int }

    static func span(_ s: Stage) -> Span {
        switch s {
        case .booting(let first): return first ? Span(from: 0, to: 50, seconds: 420, step: 0) : Span(from: 40, to: 50, seconds: 60, step: 1)
        case .startingClaude: return Span(from: 50, to: 75, seconds: 180, step: 2)
        case .signInLink: return Span(from: 75, to: 88, seconds: 60, step: 3)
        case .waitingForSignIn: return Span(from: 88, to: 88, seconds: 1, step: 3)
        case .checking: return Span(from: 88, to: 96, seconds: 40, step: 4)
        case .running: return Span(from: 100, to: 100, seconds: 1, step: 5)
        }
    }

    /// Percentage 0…100 and the index of the step being worked on (`steps.count` when done).
    public static func progress(_ stage: Stage, secondsInStage t: Double) -> (percent: Double, step: Int) {
        let s = span(stage)
        let x = max(0, t) / s.seconds
        let f = x < 0.9 ? x : 0.9 + 0.1 * (1 - exp(-(x - 0.9) * 3))
        let pct = s.from + (s.to - s.from) * min(f, 0.999)
        var step = s.step
        if case .booting(true) = stage, pct >= 40 { step = 1 }
        return (stage == .running ? 100 : pct, step)
    }

    /// "about 3 min" for the step being worked on.
    public static func eta(_ stage: Stage, secondsInStage t: Double) -> String {
        if stage == .waitingForSignIn { return "waiting for you" }
        let left = span(stage).seconds - t
        if left <= 20 { return "almost" }
        if left < 90 { return "under a minute" }
        return "about \(Int((left / 60).rounded())) min"
    }
}
