import SwiftUI

enum SettingsPage: String, CaseIterable {
    case dictation = "Dictation", history = "History", style = "Writing style", words = "Dictionary"
    case snippets = "Snippets", voice = "My Voice", audio = "Audio & access"

    var symbol: String {
        switch self {
        case .dictation: "waveform"
        case .history: "clock.arrow.circlepath"
        case .style: "textformat"
        case .words: "character.book.closed"
        case .snippets: "text.quote"
        case .voice: "person.wave.2"
        case .audio: "slider.horizontal.3"
        }
    }
}

extension Color {
    static let flowAccent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.48, green: 0.74, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.06, green: 0.30, blue: 0.72, alpha: 1)
    })
    static let surface = Color(nsColor: .controlBackgroundColor)
}

struct SettingsView: View {
    @ObservedObject var app: AppController
    private let initialPage: SettingsPage
    private var page: SettingsPage { app.selectedPage ?? initialPage }

    init(app: AppController, initialPage: SettingsPage? = nil) {
        self.app = app
        self.initialPage = initialPage ?? (app.mic == .authorized ? .dictation : .audio)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(page.rawValue).font(.system(size: 25, weight: .semibold))
                    Spacer()
                    if page == .dictation {
                        Button(action: app.showSample) {
                            Label("Show preview", systemImage: "waveform")
                        }
                        .disabled(app.busy)
                        .help("Show an example of the live transcript without using the mic")
                    }
                }
                .padding(.bottom, 20)
                switch page {
                case .dictation: home
                case .history: HistoryPage(app: app, history: app.history)
                case .style: StylePage(app: app)
                case .words: VocabularyPage(app: app, kind: .word)
                case .snippets: VocabularyPage(app: app, kind: .snippet)
                case .voice: VoicePage(app: app, voice: app.voice)
                case .audio: AudioPage(app: app)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 30)
            .padding(.top, 34)
            .padding(.bottom, 23)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 826, height: 584)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(.flowAccent)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.refreshPermissions()
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                if NSApp.isActive && !app.busy { app.refreshPermissions() }
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
                Text("Voxa").font(.system(size: 19, weight: .bold)).tracking(-0.45)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 19)
            ForEach(SettingsPage.allCases, id: \.self) { destination in
                if destination == .voice { Divider().padding(.horizontal, 9).padding(.vertical, 8) }
                Button {
                    app.selectedPage = destination
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: destination.symbol)
                            .font(.system(size: 15, weight: .medium)).frame(width: 20)
                        Text(destination.rawValue).font(.system(size: 13, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.90)
                        Spacer(minLength: 0)
                        if destination == .audio && (!app.accessibility || !app.ready && app.voice.ready) && !app.probing
                            || destination == .voice && !app.voice.ready && !app.voice.busy {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        }
                    }
                    .frame(height: 36).padding(.horizontal, 11)
                    .foregroundStyle(page == destination ? Color.flowAccent : .primary)
                    .contentShape(Rectangle())
                    .background(page == destination ? Color.flowAccent.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == destination ? .isSelected : [])
            }
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Circle().fill(app.ready ? Color.flowAccent : Color.orange).frame(width: 8, height: 8)
                    Text(status).font(.system(size: 12, weight: .medium))
                }
                Text(app.engine?.label ?? "English").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.bottom, 9).padding(.leading, 11)
            Divider().padding(.horizontal, 9)
            HStack {
                Label("On this Mac", systemImage: "lock.fill")
                Spacer()
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   Bundle.main.bundleIdentifier == "local.flowclone.FlowLocal" {
                    Text(version).monospacedDigit().accessibilityLabel("Version " + version)
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            .padding(.horizontal, 11).padding(.top, 10)
        }
        .padding(.top, 41)
        .padding(.bottom, 24)
        .padding(.horizontal, 13)
        .frame(width: 198)
        .background(Color.primary.opacity(0.035))
    }

    private var status: String {
        if app.voice.phase == .recording { return "Recording sample" }
        if app.voice.busy { return "Preparing voice…" }
        if app.busy { return "Dictating" }
        if app.ready { return app.accessibility ? "Ready" : "Copy only" }
        return app.probing ? "Preparing…" : "Check setup"
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 14) {
            ShortcutBanner(shortcut: app.shortcut, recording: app.recordingShortcut == .dictation) {
                app.recordShortcut(.dictation)
            }
            .disabled(app.busy || app.voice.busy)
            .onDisappear { app.cancelShortcutRecording() }
            VStack(spacing: 0) {
                ShortcutRow(app: app, target: .dictation)
                Divider()
                ShortcutRow(app: app, target: .handsFree)
                Divider()
                HStack(spacing: 18) {
                    SettingRow("Sound effects") {
                        Toggle("Sound effects", isOn: $app.soundEffects).flowSwitch()
                    }.help("Play a soft sound when dictation starts, finishes or is cancelled")
                    Divider().frame(height: 20)
                    SettingRow("Idle indicator") {
                        Toggle("Idle indicator", isOn: $app.idleIndicator).flowSwitch()
                    }.help("Show a small blank pill above the Dock. Click it for hands-free dictation.")
                }
            }
            .flowGroup()

            if !app.ready || !app.accessibility || app.modelIssue != nil || app.testNextHold {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(Color.flowAccent)
                    Text(setupInformation).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if app.voice.ready { Button("Audio & access") { app.selectedPage = .audio } }
                    else { Button("My Voice") { app.selectedPage = .voice } }
                }.frame(minHeight: 32)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Try it here").font(.headline)
                    Spacer()
                    Button("Clear") { app.practice?.clear() }.buttonStyle(.link)
                }
                PracticeEditor(app: app)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(.primary.opacity(0.12)))
                Text("Edit the text, then dictate again at your cursor. This field clears when you leave.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var setupInformation: String {
        if app.testNextHold { return "Your next dictation uses sample text with the mic off." }
        if !app.voice.ready { return app.voice.issue ?? "Preparing My Voice…" }
        if let error = app.modelIssue { return error }
        if !app.ready { return app.probing ? "Preparing on-device speech…" : "Finish setup to start dictating." }
        return "Enable Accessibility to paste into other apps."
    }
}

struct SettingRow<Controls: View>: View {
    let title: String
    let detail: String?
    let controls: Controls

    init(_ title: String, detail: String? = nil, @ViewBuilder controls: () -> Controls) {
        self.title = title
        self.detail = detail
        self.controls = controls()
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            controls
        }.padding(.vertical, detail == nil ? 9 : 12)
    }
}

extension View {
    func flowGroup() -> some View {
        self.padding(.horizontal, 16)
            .background(Color.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.08)))
    }

    func flowSwitch() -> some View {
        self.labelsHidden().toggleStyle(.switch).controlSize(.small)
    }
}

private struct ShortcutRow: View {
    @ObservedObject var app: AppController
    let target: ShortcutTarget
    private var primary: Bool { target == .dictation }
    private var shortcut: Shortcut { primary ? app.shortcut : app.handsFreeShortcut }
    private var recording: Bool { app.recordingShortcut == target }
    private var title: String { primary ? "Keyboard shortcut" : "Extra hands-free shortcut" }
    private var issue: String? { primary ? app.shortcutError : app.handsFreeError }

    private var detail: String {
        if recording { return "Press and release your keys. Escape cancels." }
        if let issue { return issue }
        if shortcut == .fn { return "Set the Globe key to “Do Nothing” in macOS." }
        if primary { return "Click the shortcut to change it." }
        return app.handsFreeEnabled ? "Press once to start or stop." : "Click to set a shortcut and turn it on."
    }

    var body: some View {
        SettingRow(title, detail: detail) {
            if !recording && app.permissionRequest?.target == target {
                Button("Enable", action: app.retryShortcut)
            } else if !recording && shortcut == .fn,
                      let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                Button("Keyboard Settings") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.link).font(.callout)
            }
            HStack(spacing: 4) {
                Button { app.recordShortcut(target) } label: {
                    HStack(spacing: 8) {
                        Text(recording ? "Press shortcut…" : shortcut.label)
                            .fontWeight(.medium).lineLimit(1)
                        Image(systemName: recording ? "keyboard" : "pencil").font(.caption)
                    }
                    .frame(minWidth: 105)
                }
                .foregroundStyle(recording ? Color.flowAccent : Color.primary)
                .accessibilityLabel("Change " + title)
                .accessibilityValue(recording ? "Press shortcut" : shortcut.label)
                .help("Click and press your new shortcut. Escape cancels.")
                Menu {
                    Button("Use Default (\(target.defaultShortcut.label))") {
                        app.chooseShortcut(target.defaultShortcut, for: target)
                    }
                    Button("Use Fn / Globe") { app.chooseShortcut(.fn, for: target) }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(title + " options")
            }
            if !primary {
                Toggle(title, isOn: Binding(get: { app.handsFreeEnabled }, set: app.allowHandsFree))
                    .flowSwitch()
            }
        }
        .disabled(app.busy || app.voice.busy)
    }
}

private struct ShortcutBanner: View {
    let shortcut: Shortcut
    let recording: Bool
    let record: () -> Void

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color(red: 0.09, green: 0.18, blue: 0.34),
                                    Color(red: 0.03, green: 0.07, blue: 0.16)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                let ink = Gradient(colors: [Color(red: 0.57, green: 0.79, blue: 1),
                                            Color(red: 0.13, green: 0.41, blue: 1)])
                for index in 0..<43 {
                    let t = CGFloat(index) / 42
                    let envelope = exp(-pow((t - 0.56) / 0.35, 2))
                    let signal = abs(sin(10.5 * t) + 0.34 * cos(33 * t))
                    let height = 3.5 + envelope * (11 + signal * 61)
                    let rect = CGRect(x: size.width - 205 + CGFloat(index) * 5,
                                      y: (size.height - height) / 2, width: 3.5, height: height)
                    context.opacity = Double(0.22 + 0.78 * envelope)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2),
                                 with: .linearGradient(ink, startPoint: rect.origin,
                                                       endPoint: CGPoint(x: rect.minX, y: rect.maxY)))
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Hold to speak or double-tap for hands-free").font(.system(size: 15, weight: .medium))
                Button(action: record) {
                    HStack(spacing: 6) {
                        ForEach(recording ? ["Press shortcut…"] : shortcut.parts, id: \.self) { part in
                            Text(part).font(.system(size: 18, weight: .medium))
                                .padding(.horizontal, 11).frame(minWidth: 36, minHeight: 34)
                                .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.27)))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change dictation shortcut")
                .accessibilityValue(recording ? "Press shortcut" : shortcut.label)
                .help("Click to change your shortcut")
                Text("Click where you want the text before you finish.\nRelease, tap again or click ✓ to paste. Esc or × cancels.").font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.78))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
        }.frame(height: 126).clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
