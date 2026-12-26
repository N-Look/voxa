import Foundation

@MainActor
protocol SpeechSession: AnyObject {
    var settledText: String { get }
    func start(onText: @escaping (String) -> Void, onLevel: @escaping (Float) -> Void,
               onFailure: @escaping (String) -> Void) async throws
    /// Close the input synchronously before querying a potentially slow editor.
    func endCapture()
    func stop() async throws -> String
    func cancel()
}

extension SpeechSession {
    // Fixture and paste-test sessions have no microphone.
    func endCapture() {}
}

enum InsertionResult {
    case inserted
    case posted // Command-V was sent to an editor with no readable selection.
    case refused
    case blocked(String)
    case unverified
}

@MainActor
protocol InsertionTarget {
    /// Respect cancellation before writing and finish any clipboard cleanup before returning.
    func insert(_ text: String) async -> InsertionResult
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
    struct ReleaseDestination {
        let target: Target?
        var problem: String?
        var applicationID: String?
        var blocksHistory = false
    }

    private final class Take {
        enum Phase { case starting, recording, finishing, complete }
        var phase = Phase.starting
        var text = ""
        var failure: String?
        var original: String?
        var released: Date?
        var saveFinal: ((String, Date) -> Void)?
        var formatter: DictationFormatter?
        var captureAtRelease: (() -> ReleaseDestination)?
        let speech: any SpeechSession
        var target: Target?
        var unavailableReason: String?
        init(_ speech: any SpeechSession, _ target: Target?, _ unavailableReason: String?,
             _ formatter: DictationFormatter?) {
            self.speech = speech
            self.target = target
            self.unavailableReason = unavailableReason
            self.formatter = formatter
        }
    }

    private var queue: [Take] = []
    private var active: Take?
    private var insertion: Task<Void, Never>?
    private var nextNotice: String?
    private(set) var uninserted: [UninsertedText] = []
    var onEvent: (HoldEvent) -> Void = { _ in }
    var onProcessed: (String, String) -> Void = { _, _ in }
    var onConfirmed: (Target, String) -> Void = { _, _ in }
    var busy: Bool { !queue.isEmpty }
    var isHolding: Bool { active != nil }

    func press(speech: any SpeechSession, target: Target? = nil, unavailableReason: String? = nil,
               formatter: DictationFormatter? = nil,
               saveFinal: ((String, Date) -> Void)? = nil,
               captureAtRelease: (() -> ReleaseDestination)? = nil) {
        guard active == nil else { return }
        let take = Take(speech, target, unavailableReason, formatter)
        take.saveFinal = saveFinal
        take.captureAtRelease = captureAtRelease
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
        take.released = Date()
        take.speech.endCapture()
        // Choose the destination exactly once, at the user's finish gesture.
        // A later final result or an earlier queued paste must not retarget it.
        if let capture = take.captureAtRelease {
            take.captureAtRelease = nil
            let destination = capture()
            guard take.phase == .finishing else { return }
            take.target = destination.target
            take.unavailableReason = destination.problem
            take.formatter = take.formatter?.forApplication(destination.applicationID)
            if destination.blocksHistory { take.saveFinal = nil }
        }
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
                if let formatter = take.formatter, !text.isEmpty {
                    take.original = text
                    take.text = formatter.format(text)
                    if take.text != text && self.queue.last === take {
                        self.onEvent(.transcript(take.text, settled: take.text))
                    }
                } else {
                    take.text = text
                }
                take.phase = .complete
                self.drain()
            } catch {
                self.fail(take, reason: error.localizedDescription)
            }
        }
    }

    /// Explicit cancellation discards only the current hold. Older released
    /// takes keep their place in the insertion queue.
    func cancelCurrent() {
        guard let take = active else { return }
        active = nil
        take.phase = .complete
        take.text = ""
        take.speech.cancel()
        drain()
    }

    func interrupt() {
        // A screen lock, input loss or a missing key-up must prevent *all*
        // pending automatic writes, including already finished queued holds.
        guard busy else { return }
        active = nil
        insertion?.cancel()
        for take in queue {
            guard take.failure == nil else { continue }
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
        // Keep the first take queued until its target has finished restoring the
        // clipboard. A new hold can record and finish while that task is suspended.
        guard insertion == nil else { return }
        while let take = queue.first, take.phase == .complete {
            let text = take.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let original = take.original, take.failure == nil {
                onProcessed(original, text)
                if !text.isEmpty, let time = take.released { take.saveFinal?(text, time) }
                take.original = nil
                take.saveFinal = nil
            }
            if !text.isEmpty, take.failure == nil, let target = take.target {
                insertion = Task { [weak self] in
                    let result: InsertionResult
                    if Task.isCancelled {
                        result = .refused
                    } else {
                        result = await target.insert(text)
                    }
                    self?.finishInsertion(result, text: text, target: target)
                }
                return
            }
            queue.removeFirst()
            if text.isEmpty {
                if let failure = take.failure { nextNotice = failure }
            } else {
                saveForCopy(text, reason: take.failure ?? take.unavailableReason)
            }
        }
        if queue.isEmpty {
            onEvent(nextNotice.map(HoldEvent.notice) ?? .idle)
            nextNotice = nil
        } else if active == nil {
            onEvent(.finishing)
        }
    }

    private func finishInsertion(_ result: InsertionResult, text: String, target: Target) {
        let take = queue.removeFirst()
        insertion = nil
        switch result {
        case .inserted, .posted:
            // A cancellation during cleanup cannot undo a paste that was already posted.
            for pending in queue { pending.target?.rebase(after: target) }
            if case .inserted = result, queue.isEmpty, take.failure == nil,
               take.formatter?.canObserve(text) == true, !Task.isCancelled {
                onConfirmed(target, text)
            }
        case .unverified:
            uninserted.append(UninsertedText(text: text, uncertain: true))
            nextNotice = "Check the field before copying from the menu bar."
        case .refused:
            saveForCopy(text, reason: take.failure ?? "The field changed.")
        case .blocked(let reason):
            saveForCopy(text, reason: take.failure ?? reason)
        }
        drain()
    }

    private func saveForCopy(_ text: String, reason: String?) {
        uninserted.append(UninsertedText(text: text, uncertain: false))
        if let reason {
            nextNotice = reason + " Copy from the menu bar."
        } else {
            nextNotice = "Copy your dictation from the Flow Local menu."
        }
    }
}
