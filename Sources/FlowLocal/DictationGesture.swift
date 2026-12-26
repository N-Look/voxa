import Foundation

/// Resolves raw shortcut transitions before opening the microphone. A short
/// first tap only arms the gesture. The next down can then latch immediately.
@MainActor
final class DictationGesture {
    private enum State {
        case idle
        case pending(until: ContinuousClock.Instant)
        case holding
        case handsFree
    }

    private let holdDelay: Duration
    private let doubleTapWindow: Duration
    private let now: () -> ContinuousClock.Instant
    private var state = State.idle
    private var keyDown = false
    private var secondTapDeadline: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?

    var onPending: (Bool) -> Void = { _ in }
    var onStart: (_ handsFree: Bool) -> Bool = { _ in false }
    var onFinish: () -> Void = {}
    var onCancel: () -> Void = {}
    var onInterrupt: () -> Void = {}

    init(holdDelay: Duration = .milliseconds(145), doubleTapWindow: Duration = .milliseconds(350),
         now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.holdDelay = holdDelay
        self.doubleTapWindow = doubleTapWindow
        self.now = now
    }

    deinit { timer?.cancel() }

    var isPending: Bool {
        if case .pending = state { return true }
        return false
    }

    var isHandsFree: Bool {
        if case .handsFree = state { return true }
        return false
    }

    var isRecording: Bool {
        if case .holding = state { return true }
        return isHandsFree
    }

    func press() {
        guard !keyDown else { return }
        keyDown = true
        if isHandsFree { finish(); return }
        let time = now()
        if let secondTapDeadline, time <= secondTapDeadline {
            begin(handsFree: true)
            return
        }

        secondTapDeadline = nil
        let deadline = time + holdDelay
        state = .pending(until: deadline)
        timer = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard let self, !Task.isCancelled, self.keyDown, self.isPending else { return }
            self.timer = nil
            self.begin(handsFree: false)
        }
        onPending(true)
    }

    func release() {
        guard keyDown else { return }
        keyDown = false
        switch state {
        case .pending(let deadline):
            let time = now()
            // If the main thread stalled, an overdue timer must not turn
            // an already released long press into a future double tap.
            clear(armedUntil: time < deadline ? time + doubleTapWindow : nil)
        case .holding:
            finish()
        case .handsFree, .idle:
            break
        }
    }

    /// The dedicated hands-free shortcut can start and stop the same latch.
    func toggle() {
        if isHandsFree { finish() }
        else if !isRecording { begin(handsFree: true) }
    }

    func finish() { end(onFinish) }
    func cancel() { end(onCancel) }

    func interrupt() {
        keyDown = false
        end(onInterrupt)
    }

    /// Forget a failed session, rebind, or sleep without issuing a second stop.
    func reset() {
        keyDown = false
        clear()
    }

    private func begin(handsFree: Bool) {
        clear()
        state = handsFree ? .handsFree : .holding
        if !onStart(handsFree) { state = .idle }
    }

    private func end(_ action: () -> Void) {
        let recording = isRecording
        // Leave keyDown set until a physical release. A click on the tick
        // or an Escape while the key repeats must not start another take.
        clear()
        if recording { action() }
    }

    private func clear(armedUntil: ContinuousClock.Instant? = nil) {
        let pending = isPending
        timer?.cancel()
        timer = nil
        secondTapDeadline = armedUntil
        state = .idle
        if pending { onPending(false) }
    }
}
