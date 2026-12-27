import AVFoundation
import AppKit
import Speech
import SwiftUI

extension LocalSpeech: SpeechSession {}

@main
@MainActor
enum FlowLocalMain {
    static func main() {
        let app = NSApplication.shared
        let controller = AppController()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, ObservableObject {
    private let coordinator = HoldCoordinator<EditorTarget>()
    private let corrections = CorrectionObserver()
    let voice: VoiceSetup
    let history: DictationHistory
    @Published var selectedPage: SettingsPage?

    override convenience init() {
        self.init(voice: VoiceSetup())
    }

    init(voice: VoiceSetup, history: DictationHistory? = nil) {
        self.voice = voice
        self.history = history ?? DictationHistory()
        super.init()
    }
    weak var practice: PracticeTextView?
    private let key = HoldShortcut()
    private let toggleKey = HoldShortcut()
    private let escape = HoldShortcut()
    private let chordEscape = HoldShortcut()
    private let gesture = DictationGesture()
    private let sounds = DictationSounds()
    private let panel = PreviewPanel(dock: DockTracker())
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var preferences: NSWindow?
    private var dismiss: Task<Void, Never>?
    private var sampleTimer: Task<Void, Never>?
    private var sleeping = false
    private var runningSample = false
    private var formatter = DictationFormatter(.read())
    private var recent: (original: String, inserted: String)?
    private var expiry: Task<Void, Never>?
    @Published var settings = DictationSettings.read() {
        didSet {
            settings.save()
            formatter = DictationFormatter(settings)
            if !settings.canLearn { corrections.stop() }
            if !settings.recoverLast { forgetRecent() }
        }
    }

    @Published private(set) var engine: SpeechEngine?
    @Published private(set) var preferParakeet = ParakeetService.bundledModel != nil
        && UserDefaults.standard.string(forKey: "recognizer") != "apple"
    @Published private(set) var modelIssue: String?
    @Published private(set) var probing = false
    @Published private(set) var shortcut = Shortcut(rawValue: UserDefaults.standard.string(forKey: "shortcut") ?? "") ?? .controlShiftSpace
    @Published private(set) var bound = false
    @Published private(set) var shortcutError: String?
    private let recorder = ShortcutRecorder()
    @Published private(set) var recordingShortcut: ShortcutTarget?
    @Published private(set) var permissionRequest: (target: ShortcutTarget, choice: Shortcut)?
    @Published private(set) var handsFreeShortcut = Shortcut(rawValue: UserDefaults.standard.string(forKey: "handsFreeShortcut") ?? "") ?? .handsFree
    @Published private(set) var handsFreeEnabled = false
    @Published private(set) var handsFreeError: String?
    @Published var soundEffects = UserDefaults.standard.object(forKey: "soundEffects") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(soundEffects, forKey: "soundEffects")
            if !soundEffects { sounds.stop() }
        }
    }
    @Published var idleIndicator = UserDefaults.standard.object(forKey: "idleIndicator") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(idleIndicator, forKey: "idleIndicator")
            if dismiss == nil { restoreIdle() }
        }
    }
    @Published var microphoneUID = UserDefaults.standard.string(forKey: "microphoneUID") ?? "" {
        didSet { UserDefaults.standard.set(microphoneUID, forKey: "microphoneUID") }
    }
    @Published private(set) var mic = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published private(set) var speech = SFSpeechRecognizer.authorizationStatus()
    @Published private(set) var accessibility = Destination.isTrusted
    @Published private(set) var busy = false
    @Published private(set) var testNextHold = false

    var ready: Bool {
        voice.ready && bound && engine != nil && mic == .authorized && (engine != .legacy || speech == .authorized)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        voice.changed = { [weak self] in
            self?.objectWillChange.send()
            self?.updateIcon()
        }
        voice.restoreIfNeeded()
        history.refresh()
        configureGesture()
        coordinator.onEvent = { [weak self] event in self?.render(event) }
        coordinator.onProcessed = { [weak self] in self?.remember(original: $0, inserted: $1) }
        coordinator.onConfirmed = { [weak self] target, text in
            guard let self, !self.sleeping, self.settings.canObserve(text),
                  let probe = target.correctionProbe else { return }
            self.corrections.watch(probe) { [weak self] change in
                guard let self, !self.sleeping, self.settings.canLearn else { return }
                if self.settings.observe(change) != nil { self.showNotice("Saved a spelling in Dictionary.") }
            }
        }
        chooseShortcut(shortcut, for: .dictation)
        if UserDefaults.standard.bool(forKey: "handsFree") { allowHandsFree(true) }
        observeInterruptions()
        restoreIdle()
        checkEngine()
        if !UserDefaults.standard.bool(forKey: "seenSetup") || mic != .authorized || !bound
            || CommandLine.arguments.contains("--settings") {
            showSettings()
        }
    }

    private func configureGesture() {
        key.onPress = { [weak self] in
            guard let self, !self.sleeping else { return }
            self.gesture.press()
        }
        key.onRelease = { [weak self] in self?.gesture.release() }
        key.onLoss = { [weak self] in self?.gesture.interrupt() }
        toggleKey.onPress = { [weak self] in self?.gesture.toggle() }
        escape.onPress = { [weak self] in self?.gesture.cancel() }
        chordEscape.onPress = escape.onPress
        panel.onStartHandsFree = { [weak self] in
            guard let self, !self.busy, self.recordingShortcut == nil else { return }
            self.gesture.toggle()
        }
        panel.onCancel = { [weak self] in self?.cancelListening() }
        panel.onFinish = { [weak self] in self?.finishListening() }
        gesture.onPending = { [weak self] pending in
            guard let self, !self.sleeping else { return }
            if pending {
                self.bindEscape(modifiers: self.shortcut.heldModifiers)
                if !self.busy {
                    self.dismiss?.cancel()
                    self.dismiss = nil
                    self.panel.show(on: nil)
                }
            } else {
                // The same key-down may synchronously become a real hold.
                // Don't collapse the preview between preparing and listening.
                Task { [weak self] in
                    guard let self, !self.gesture.isPending, !self.coordinator.isHolding else { return }
                    self.unbindEscape()
                    if self.dismiss == nil { self.restoreIdle() }
                }
            }
        }
        gesture.onStart = { [weak self] handsFree in
            guard let self, !self.sleeping else { return false }
            self.pressed(handsFree: handsFree)
            return self.coordinator.isHolding
        }
        gesture.onFinish = { [weak self] in self?.coordinator.release() }
        gesture.onCancel = { [weak self] in
            // Drop this preview immediately, even if an earlier paste is pending.
            self?.panel.hide()
            self?.coordinator.cancelCurrent()
        }
        gesture.onInterrupt = { [weak self] in self?.coordinator.interrupt() }
    }

    private func bindEscape(modifiers: Int) {
        _ = escape.bindEscape(modifiers: 0)
        if modifiers != 0 { _ = chordEscape.bindEscape(modifiers: modifiers) }
    }

    private func unbindEscape() {
        escape.unbind()
        chordEscape.unbind()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard history.hasPendingChanges else { return .terminateNow }
        sleeping = true
        Task {
            await history.flush()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder.stop()
        key.close()
        toggleKey.close()
        escape.close()
        chordEscape.close()
        sleeping = true
        gesture.reset()
        sounds.stop()
        voice.cancel()
        corrections.stop()
        forgetRecent()
        coordinator.interrupt()
        LocalPaste.restoreIfNeeded()
        dismiss?.cancel()
        panel.hide()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    func allowHandsFree(_ enabled: Bool) {
        guard !busy, recordingShortcut == nil, enabled != handsFreeEnabled else { return }
        if enabled {
            chooseShortcut(handsFreeShortcut, for: .handsFree)
        } else {
            toggleKey.unbind()
            handsFreeError = nil
            handsFreeEnabled = false
            UserDefaults.standard.set(false, forKey: "handsFree")
        }
    }

    func recordShortcut(_ target: ShortcutTarget) {
        guard !busy, !sleeping, !voice.busy, !gesture.isRecording else { return }
        cancelShortcutRecording()
        gesture.reset()
        unbindEscape()
        // Carbon consumes registered shortcuts before local monitors see them.
        key.unbind()
        toggleKey.unbind()
        recordingShortcut = target
        recorder.start { [weak self] result in
            guard let self else { return }
            self.cancelShortcutRecording()
            switch result {
            case .captured(let choice):
                self.chooseShortcut(choice, for: target, confirm: true)
            case .invalid(let message):
                if target == .dictation { self.shortcutError = message } else { self.handsFreeError = message }
            case .listening, .cancel: break
            }
        }
    }

    func cancelShortcutRecording() {
        guard recordingShortcut != nil else { return }
        recorder.stop()
        recordingShortcut = nil
        if bound && !key.bind(shortcut) {
            bound = false
            shortcutError = "Can’t restore \(shortcut.label). Click to choose another shortcut."
        }
        if handsFreeEnabled && !toggleKey.bind(handsFreeShortcut) {
            handsFreeEnabled = false
            handsFreeError = "Can’t restore \(handsFreeShortcut.label). Choose another shortcut."
        }
        updateIcon()
    }

    func chooseShortcut(_ choice: Shortcut, for target: ShortcutTarget, confirm: Bool = false) {
        guard !busy, recordingShortcut == nil else { return }
        let primary = target == .dictation
        let other = primary ? (handsFreeEnabled ? handsFreeShortcut : nil) : shortcut
        var error: String?
        if permissionRequest?.target == target { permissionRequest = nil }
        if let issue = choice.validationError {
            error = issue
        } else if let other, choice.conflicts(with: other) {
            error = "This overlaps the other shortcut. Choose different keys."
        } else if confirm && !ShortcutRecorder.confirm(choice) {
            return
        } else if (primary ? key : toggleKey).bind(choice) {
            gesture.reset()
            if primary {
                shortcut = choice
                bound = true
                UserDefaults.standard.set(choice.rawValue, forKey: "shortcut")
            } else {
                handsFreeShortcut = choice
                handsFreeEnabled = true
                UserDefaults.standard.set(choice.rawValue, forKey: "handsFreeShortcut")
                UserDefaults.standard.set(true, forKey: "handsFree")
            }
        } else if choice.isModifierOnly {
            permissionRequest = (target, choice)
            error = "\(choice.label) needs Input Monitoring access."
        } else {
            error = "Can’t register \(choice.label). Try different keys."
        }
        if primary { shortcutError = error } else { handsFreeError = error }
        updateIcon()
    }

    func retryShortcut() {
        guard let request = permissionRequest else { return }
        if !CGPreflightListenEventAccess() && !CGRequestListenEventAccess() {
            privacySettings("ListenEvent")
        } else {
            chooseShortcut(request.choice, for: request.target)
        }
    }

    func checkEngine() {
        guard !probing, !busy else { return }
        probing = true
        modelIssue = nil
        Task {
            engine = await LocalSpeech.availableEngine()
            refreshPermissions()
            if preferParakeet, let directory = ParakeetService.bundledModel {
                do {
                    try await ParakeetService.shared.prepare(at: directory)
                    engine = .parakeet
                } catch {
                    modelIssue = "Parakeet couldn’t load." + (engine == nil ? "" : " Using Apple speech.")
                }
            } else if engine != nil {
                await ParakeetService.shared.unload()
            }
            probing = false
            refreshPermissions()
            if !ready, !voice.busy { showSettings() }
        }
    }

    func selectParakeet(_ enabled: Bool) {
        guard !busy, !probing, enabled != preferParakeet else { return }
        preferParakeet = enabled
        UserDefaults.standard.set(enabled ? "parakeet" : "apple", forKey: "recognizer")
        checkEngine()
    }

    func refreshPermissions() {
        let newMic = AVCaptureDevice.authorizationStatus(for: .audio)
        let newSpeech = SFSpeechRecognizer.authorizationStatus()
        let newAccess = Destination.isTrusted
        if newMic != mic { mic = newMic }
        if newSpeech != speech { speech = newSpeech }
        if newAccess != accessibility { accessibility = newAccess }
        updateIcon()
    }

    func requestMic() {
        if mic == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refreshPermissions()
            }
        } else {
            privacySettings("Microphone")
        }
    }

    func requestSpeech() {
        guard engine == .legacy else { return }
        if speech == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { [weak self] _ in
                Task { @MainActor in self?.refreshPermissions() }
            }
        } else {
            privacySettings("SpeechRecognition")
        }
    }

    func requestAccessibility() {
        Destination.requestAccess()
        privacySettings("Accessibility")
    }

    private func privacySettings(_ service: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + service) {
            NSWorkspace.shared.open(url)
        }
    }

    private func pressed(handsFree: Bool) {
        guard !sleeping, !coordinator.isHolding else { return }
        guard !voice.busy else {
            showNotice("My Voice is busy. Try again when setup finishes.")
            return
        }
        corrections.finishEditing()
        refreshPermissions()
        let speech: any SpeechSession
        if testNextHold {
            disarmTest()
            speech = PasteSample()
        } else if !voice.ready {
            showNotice("Open My Voice in Settings to retry setup or turn filtering off.")
            return
        } else if ready, let engine {
            let local = LocalSpeech(engine: engine, microphoneUID: microphoneUID, review: settings.reviewsSpeech,
                                    voice: voice.enabled ? voice.profile : nil)
            local.onMicrophone = { [weak self] event in
                guard let self, self.soundEffects, !self.sleeping else { return }
                switch event {
                case .opened: self.sounds.play(.start)
                case .stopped: self.sounds.play(.finish)
                case .cancelled: self.sounds.play(.cancel)
                }
            }
            speech = local
        } else {
            if probing { showNotice("Checking on-device speech. Try again shortly.") }
            else { showSettings() }
            return
        }
        runningSample = speech is PasteSample
        if handsFree { bindEscape(modifiers: Shortcut.carbon(NSEvent.modifierFlags)) }
        let writing = runningSample ? nil : formatter
        let adapt = !runningSample && settings.cleanup != .verbatim
        let save = runningSample || Destination.secureInput ? nil : history.recorder()
        let final: DictationHistory.Recorder = { text, timestamp in
            if !Destination.secureInput { save?(text, timestamp) }
        }
        coordinator.press(speech: speech, formatter: writing, saveFinal: final, captureAtRelease: { [weak self] in
            guard let self, !self.sleeping else {
                return .init(target: nil, problem: "Dictation interrupted.", blocksHistory: true)
            }
            return self.releaseDestination(adapt: adapt)
        })
    }

    private func releaseDestination(adapt: Bool) -> HoldCoordinator<EditorTarget>.ReleaseDestination {
        guard !Destination.secureInput else {
            return .init(target: nil, problem: "Secure input is active.", blocksHistory: true)
        }
        guard let front = NSWorkspace.shared.frontmostApplication else {
            return .init(target: nil, problem: "No app was focused when you finished.", blocksHistory: true)
        }
        if front.processIdentifier == getpid(), let editor = practice,
           let target = PracticeInsertion(editor, adaptToSentence: adapt) {
            panel.move(to: editor.window?.screen)
            return .init(target: .practice(target), applicationID: front.bundleIdentifier)
        }
        let result = Destination.capture(front: front)
        result.target?.adaptToSentence = adapt
        result.target?.anotherHold = { [weak self] in self?.coordinator.isHolding == true }
        panel.move(to: result.target?.screen)
        return .init(target: result.target.map(EditorTarget.external), problem: result.problem,
                     applicationID: front.bundleIdentifier, blocksHistory: result.blocksHistory)
    }

    private func remember(original: String, inserted: String) {
        forgetRecent()
        guard settings.recoverLast, !sleeping else { return }
        recent = (original, inserted)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            self?.forgetRecent()
        }
    }

    @objc private func forgetRecent() {
        expiry?.cancel()
        expiry = nil
        recent = nil
    }

    func toggleTest() {
        if testNextHold {
            disarmTest()
            restoreIdle()
            return
        }
        guard !busy, accessibility, bound else { return }
        testNextHold = true
        showNotice("Start with " + shortcut.label + ". Click a field before finishing to paste “Voxa test” without the mic.")
        sampleTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            self?.disarmTest()
        }
    }

    private func disarmTest() {
        sampleTimer?.cancel()
        sampleTimer = nil
        testNextHold = false
    }

    private func render(_ event: HoldEvent) {
        if !coordinator.isHolding, !gesture.isPending {
            if gesture.isRecording { gesture.reset() }
            unbindEscape()
        }
        if coordinator.busy != busy {
            busy = coordinator.busy
            updateIcon()
        }
        guard !sleeping else { return }
        switch event {
        case .preparing:
            dismiss?.cancel()
            dismiss = nil
            panel.show(on: nil)
        case .listening:
            if runningSample { panel.sample(handsFree: gesture.isHandsFree) }
            else { panel.listening(handsFree: gesture.isHandsFree, matchingVoice: voice.enabled) }
        case let .transcript(text, settled): panel.update(text: text, settled: settled)
        case let .level(value): panel.setLevel(value)
        case .finishing: panel.finishing()
        case let .notice(message): showNotice(message)
        case .idle: restoreIdle()
        }
    }

    private func restoreIdle() {
        guard !sleeping, !busy, !gesture.isPending else { return }
        dismiss?.cancel()
        dismiss = nil
        if idleIndicator { panel.idle() } else { panel.hide() }
    }

    private func showNotice(_ message: String) {
        guard !busy, !sleeping else { return }
        dismiss?.cancel()
        panel.notice(message)
        dismiss = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.restoreIdle()
        }
    }

    func showSample() {
        guard !busy, !sleeping else { return }
        dismiss?.cancel()
        panel.show(on: preferences?.screen)
        panel.sample()
        dismiss = Task { [weak self] in
            let settled = "Let’s move the review to Thursday."
            let words = (settled + " I’ll send a new invite.").split(separator: " ")
            for i in words.indices {
                guard !Task.isCancelled else { return }
                let text = words[...i].joined(separator: " ")
                self?.panel.setLevel([0.4, 0.75, 0.3, 0.9, 0.5][i % 5])
                self?.panel.update(text: text, settled: text.hasPrefix(settled) ? settled : "")
                do { try await Task.sleep(for: .milliseconds(175)) } catch { return }
            }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.restoreIdle()
        }
    }

    private func updateIcon() {
        panel.isReady = ready && !sleeping
        let recording = busy || voice.phase == .recording
        if recording || !coordinator.uninserted.isEmpty {
            let symbol = recording ? "waveform.circle.fill" : "waveform.badge.exclamationmark"
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Voxa")
            image?.isTemplate = true
            item.button?.image = image ?? VoxaMark.menuImage
        } else {
            item.button?.image = VoxaMark.menuImage
        }
        item.button?.toolTip = ready ? "Hold \(shortcut.label) to speak or double-tap for hands-free" : "Voxa · Set up dictation"
    }

    @objc func showSettings() { openSettings() }
    @objc private func showHistory() { openSettings(page: .history) }

    private func openSettings(page: SettingsPage? = nil) {
        refreshPermissions()
        if let page { selectedPage = page }
        if preferences == nil {
            let content = NSHostingController(rootView: SettingsView(app: self))
            let window = NSWindow(contentViewController: content)
            window.delegate = self
            window.title = "Voxa"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.center()
            preferences = window
        }
        UserDefaults.standard.set(true, forKey: "seenSetup")
        NSApp.activate(ignoringOtherApps: true)
        preferences?.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        cancelShortcutRecording()
    }

    func windowWillClose(_ notification: Notification) {
        cancelShortcutRecording()
        if selectedPage == .history { selectedPage = .dictation }
        voice.cancel()
        corrections.stop()
        practice?.clear()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshPermissions()
        menu.removeAllItems()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector? = nil, key: String = "") -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.target = self
            entry.isEnabled = action != nil
            menu.addItem(entry)
            return entry
        }

        let title = ready ? "Hold \(shortcut.label) or double-tap for hands-free" : "Set up dictation to get started"
        if voice.canCancel {
            _ = add("Cancel Voice Setup", #selector(cancelVoiceSetup))
        } else if coordinator.isHolding {
            _ = add("Finish and Paste", #selector(finishListening))
            _ = add("Stop Listening", #selector(stopListening))
            _ = add("Cancel Dictation", #selector(cancelListening))
        } else {
            _ = add(title)
        }
        if !accessibility { _ = add("Copy only · Allow Accessibility to paste") }
        if let recent, !sleeping, !busy {
            menu.addItem(.separator())
            if !recent.inserted.isEmpty {
                _ = add("Copy Last Dictation", #selector(copyRecent))
            }
            if recent.inserted != recent.original {
                _ = add("Copy Original Before Cleanup", #selector(copyOriginal))
            }
            _ = add("Dismiss Last Copy Options", #selector(forgetRecent))
        }
        if !coordinator.uninserted.isEmpty {
            menu.addItem(.separator())
            _ = add("Not pasted or unconfirmed")
            for result in coordinator.uninserted.reversed() {
                let time = result.date.formatted(date: .omitted, time: .standard)
                let label = result.uncertain ? "Copy \(time) · Check field first" : "Copy \(time)"
                let copy = add(label, #selector(copyResult(_:)))
                copy.representedObject = result.id as NSUUID
            }
            _ = add("Discard Unpasted Text…", #selector(discardResults))
        }
        menu.addItem(.separator())
        let historyTitle = history.issue != nil ? "History Needs Attention…" :
            (history.enabled ? "Dictation History…" : "Dictation History (Paused)…")
        _ = add(historyTitle, #selector(showHistory))
        _ = add("Settings…", #selector(showSettings), key: ",")
        _ = add("Quit Voxa", #selector(quit), key: "q")
    }

    @objc private func stopListening() {
        guard coordinator.isHolding else { return }
        key.reset()
        gesture.interrupt()
    }

    @objc private func cancelVoiceSetup() { voice.cancel() }

    @objc private func finishListening() {
        gesture.finish()
    }

    @objc private func cancelListening() {
        gesture.cancel()
    }

    @objc private func copyResult(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let result = coordinator.uninserted.first(where: { $0.id == id }) else { return }
        if copyText(result.text) { coordinator.forget(id); updateIcon() }
    }

    @objc private func copyRecent() {
        if let recent { _ = copyText(recent.inserted) }
    }

    @objc private func copyOriginal() {
        if let recent { _ = copyText(recent.original) }
    }

    func copyText(_ text: String) -> Bool {
        guard !sleeping, !text.isEmpty else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        if pasteboard.setString(text, forType: .string) {
            showNotice("Copied on this Mac.")
            return true
        } else {
            showNotice("Copy failed. Check clipboard access.")
            return false
        }
    }

    private func confirmDiscard() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Discard unpasted dictation?"
        alert.informativeText = "This removes the menu’s recovery copies. Saved entries in History are separate."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc private func discardResults() {
        let ids = coordinator.uninserted.map(\.id)
        if confirmDiscard() {
            ids.forEach(coordinator.forget)
            updateIcon()
        }
    }

    @objc private func quit() {
        if !coordinator.uninserted.isEmpty && !confirmDiscard() { return }
        NSApp.terminate(nil)
    }

    private func observeInterruptions() {
        NotificationCenter.default.addObserver(self, selector: #selector(clockChanged),
                                               name: .NSSystemClockDidChange, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(stopObservingEdits),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(suspend), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(wake), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(suspend), name: .init("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(wake), name: .init("com.apple.screenIsUnlocked"), object: nil)
    }

    @objc private func suspend() {
        sleeping = true
        cancelShortcutRecording()
        history.suspend()
        voice.cancel()
        corrections.stop()
        forgetRecent()
        disarmTest()
        dismiss?.cancel()
        dismiss = nil
        key.reset()
        toggleKey.reset()
        gesture.reset()
        unbindEscape()
        sounds.stop()
        coordinator.interrupt()
        panel.hide()
    }

    @objc private func wake() {
        sleeping = false
        history.wake()
        refreshPermissions()
        restoreIdle()
    }
    @objc private func clockChanged() { history.refresh() }
    @objc private func stopObservingEdits() { corrections.stop() }
}

/// Exercise the same press, release and target checks without opening the mic.
@MainActor
final class PasteSample: SpeechSession {
    let settledText = "Voxa test"
    func start(onText: @escaping (String) -> Void, onLevel: @escaping (Float) -> Void,
               onFailure: @escaping (String) -> Void) async throws {
        onText(settledText)
    }
    func stop() async throws -> String { settledText }
    func cancel() {}
}
