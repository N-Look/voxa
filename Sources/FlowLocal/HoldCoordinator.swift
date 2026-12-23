import Foundation

@MainActor
protocol SpeechSession: AnyObject {
    var settledText: String { get }
    func start(onText: @escaping (String) -> Void, onLevel: @escaping (Float) -> Void,
               onFailure: @escaping (String) -> Void) async throws
    func stop() async throws -> String
    func cancel()
}

enum InsertionResult { case inserted, refused, unverified }

@MainActor
protocol InsertionTarget: AnyObject {
    func insert(_ text: String) -> InsertionResult
    func rebase(after previous: Self)
}

enum HoldEvent: Equatable {
    case preparing, listening, finishing, idle
    case transcript(String, settled: String)
    case level(Float)
    case notice(String)
}

struct UninsertedText: Identifiable {
    let id = UUID()
    let date = Date()
    let text: String
    let uncertain: Bool
}

/// Key releases close the mic immediately. Results may finish out of order,
/// so only the first outstanding hold is allowed to write to another app.
@MainActor
final class HoldCoordinator<Target: InsertionTarget> {
    private final class Take {
        enum Phase { case starting, recording, finishing, complete }
        var phase = Phase.starting
        var text = ""
        var failure: String?
        let speech: any SpeechSession
        let target: Target?
        init(_ speech: any SpeechSession, _ target: Target?) {
            self.speech = speech
            self.target = target
        }
    }

    private var queue: [Take] = []
    private var active: Take?
    private var nextNotice: String?
    private(set) var uninserted: [UninsertedText] = []
    var onEvent: (HoldEvent) -> Void = { _ in }
    var busy: Bool { !queue.isEmpty }
    var isHolding: Bool { active != nil }

    func press(speech: any SpeechSession, target: Target?) {
        guard active == nil else { return }
        let take = Take(speech, target)
        queue.append(take)
        active = take
        onEvent(.preparing)
        Task { [weak self, weak take] in
            guard let self, let take, take.phase == .starting else { return }
            do {
                try await speech.start(
                    onText: { [weak self, weak take] text in
                        guard let self, let take, take.phase != .complete else { return }
                        take.text = text
                        if self.queue.last === take {
                            self.onEvent(.transcript(text, settled: take.speech.settledText))
                        }
                    },
                    onLevel: { [weak self, weak take] value in
                        guard let self, let take, self.active === take else { return }
                        self.onEvent(.level(value))
                    },
                    onFailure: { [weak self, weak take] reason in
                        if let take { self?.fail(take, reason: reason) }
                    }
                )
                guard take.phase == .starting else { return }
                take.phase = .recording
                self.onEvent(.listening)
            } catch {
                self.fail(take, reason: error.localizedDescription)
            }
        }
    }

    func release() {
        guard let take = active else { return }
        active = nil
        if take.phase == .starting {
            take.phase = .complete
            take.text = ""
            take.speech.cancel()
            drain()
            return
        }
        take.phase = .finishing
        onEvent(.finishing)
        Task { [weak self, weak take] in
            guard let self, let take, take.phase == .finishing else { return }
            do {
                let text = try await take.speech.stop()
                guard take.phase == .finishing else { return }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !take.text.isEmpty {
                    self.fail(take, reason: "Couldn’t finish the last words.")
                    return
                }
                take.text = text
                take.phase = .complete
                self.drain()
            } catch {
                self.fail(take, reason: error.localizedDescription)
            }
        }
    }

    func interrupt() {
        // A screen lock, input loss or a missing key-up must prevent *all*
        // pending automatic writes, including already finished queued holds.
        guard busy else { return }
        active = nil
        for take in queue {
            take.phase = .complete
            take.failure = "Dictation interrupted."
            take.speech.cancel()
        }
        drain()
    }

    func forget(_ id: UUID) {
        uninserted.removeAll { $0.id == id }
    }

    private func fail(_ take: Take, reason: String) {
        guard take.phase != .complete else { return }
        if active === take { active = nil }
        take.phase = .complete
        take.failure = reason
        take.speech.cancel()
        drain()
    }

    private func drain() {
        while let take = queue.first, take.phase == .complete {
            queue.removeFirst()
            let text = take.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                if let failure = take.failure { nextNotice = failure }
                continue
            }
            var uncertain = false
            if take.failure == nil, let target = take.target {
                switch target.insert(text) {
                case .inserted:
                    for pending in queue { pending.target?.rebase(after: target) }
                    continue
                case .unverified: uncertain = true
                case .refused: break
                }
            }
            uninserted.append(UninsertedText(text: text, uncertain: uncertain))
            if let failure = take.failure {
                nextNotice = failure + " Copy from the menu bar."
            } else if uncertain {
                nextNotice = "Check the field before copying from the menu bar."
            } else if take.target != nil {
                nextNotice = "The field changed. Copy from the menu bar."
            } else {
                nextNotice = "Copy your dictation from the Flow Local menu."
            }
        }
        if queue.isEmpty {
            onEvent(nextNotice.map(HoldEvent.notice) ?? .idle)
            nextNotice = nil
        } else if active == nil {
            onEvent(.finishing)
        }
    }
}
