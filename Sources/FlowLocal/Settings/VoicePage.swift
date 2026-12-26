import AVFoundation
import SwiftUI

struct VoicePage: View {
    @ObservedObject var app: AppController
    @ObservedObject var voice: VoiceSetup
    @State private var confirmForget = false
    @State private var replacing = false

    private var needsSetup: Bool { !voice.configured || replacing || voice.canCancel }
    private var recording: Bool { voice.phase == .recording }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(systemName: "person.wave.2.fill")
                        .font(.system(size: 24, weight: .medium)).foregroundStyle(Color.flowAccent)
                        .frame(width: 48, height: 48)
                        .background(Color.flowAccent.opacity(0.11), in: Circle())
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.headline)
                        Text("Separate your voice from background speech before previewing or pasting words.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if voice.configured || voice.enabled {
                        Toggle("Use My Voice", isOn: Binding(get: { voice.enabled }, set: voice.setEnabled))
                            .flowSwitch().disabled(voice.busy || app.busy)
                    }
                }
                .padding(.vertical, 17).flowGroup()
                if let issue = voice.issue {
                    HStack {
                        Label(issue, systemImage: "exclamationmark.circle")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if voice.enabled && voice.profile == nil && voice.available {
                            Button("Retry", action: voice.restoreIfNeeded)
                        }
                    }
                }
                if !voice.available {
                    Label("This build doesn’t include the My Voice models.", systemImage: "info.circle")
                } else if app.mic != .authorized && needsSetup {
                    SettingRow("Microphone access", detail: "Use your selected input for voice setup.") {
                        Button("Allow Microphone", action: app.requestMic)
                    }.flowGroup()
                } else if needsSetup {
                    sample
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Your voice profile").font(.headline)
                        Text("If your voice sounds different or you change microphones, record a new sample in a quiet room. Your current profile stays in place until the new one is ready.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Record a new sample…") { replacing = true }
                            .disabled(app.busy || voice.busy)
                    }.padding(.vertical, 16).flowGroup()
                }
                VStack(alignment: .leading, spacing: 10) {
                    Label("What to expect", systemImage: "waveform").font(.headline)
                    Text("The preview may take a second or two to start. Very short or quiet phrases can be missed. Similar voices, playback and overlapping speech can still get through.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Label("Private to this Mac", systemImage: "lock.fill").font(.headline).padding(.top, 4)
                    Text("The setup recording is discarded. An encrypted voice profile stays on this Mac with a key in your login keychain. Turning the filter off keeps the profile.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if voice.configured || voice.enabled {
                        Button("Delete voice profile…", role: .destructive) { confirmForget = true }
                            .buttonStyle(.link).disabled(app.busy || voice.busy)
                    }
                }
            }
            .padding(.horizontal, 1)
        }
        .onDisappear { voice.cancel() }
        .onChange(of: voice.phase) { old, new in
            if old == .saving && new == .idle && voice.issue == nil { replacing = false }
        }
        .alert("Delete your voice profile?", isPresented: $confirmForget) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { replacing = false; voice.forget() }
        } message: { Text("This turns off My Voice and removes the profile and key from this Mac.") }
    }

    private var title: String {
        switch voice.phase {
        case .loading: "Loading voice profile…"
        case .recording: "Recording your sample…"
        case .processing, .saving: "Checking your sample…"
        case .removing: "Removing profile…"
        case .idle:
            if voice.enabled { voice.ready ? "My Voice is on" : "Voice setup needs attention" }
            else { voice.configured ? "My Voice is off" : "Set up your voice" }
        }
    }

    private var sample: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(recording ? "Read aloud in your normal voice" : "Find a quiet spot and read this aloud")
                .font(.headline)
            Text("“I’m heading into the city this morning. If the traffic is light, I’ll call you when I get there.”")
                .font(.system(size: 18, weight: .medium, design: .serif)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if recording {
                HStack(spacing: 9) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    ProgressView(value: voice.progress).tint(.flowAccent)
                    Text("\(max(1, Int(ceil(8 - 8 * voice.progress))))s left").monospacedDigit().font(.callout)
                    Image(systemName: voice.level > 0.2 ? "waveform" : "mic").foregroundStyle(Color.flowAccent)
                        .frame(width: 20)
                    Button("Cancel", action: voice.cancel)
                }
            } else if voice.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(title).font(.callout)
                    Spacer()
                    if voice.canCancel { Button("Cancel", action: voice.cancel) }
                }
            } else {
                HStack {
                    Button("Record for 8 seconds") { voice.start(microphoneUID: app.microphoneUID) }
                        .buttonStyle(.borderedProminent).disabled(app.busy)
                    if replacing { Button("Cancel") { replacing = false } }
                    Spacer()
                    Text("Enables My Voice when ready.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical, 16).flowGroup()
    }
}
